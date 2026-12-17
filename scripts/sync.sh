#!/system/bin/sh
# StubGuard 摘要上报 / 同步：单一开关 sync_mode = local | export | push
#   local  : 只写 summary.json，不外发（默认）
#   export : 生成本地摘要文件（脱敏），用户自己分享，无需 GitHub 账号
#   push   : 走 GitHub REST API 走完整闭环：自检仓库 → 去重 → 上传 → 归档 → 索引
# 用法：
#   sh sync.sh              按当前 sync_mode 执行
#   STUBGUARD_MODE=push sh sync.sh   一次性指定模式（不改配置）
#   sh sync.sh check        只做仓库自检（token / 仓库 / 写权限）
#   STUBGUARD_FORCE=1 ...   忽略去重，强制重推
MODDIR=${0%/*}
MODDIR=${MODDIR%/scripts}
DATA=/data/adb/stubguard
CFG=$DATA/config.prop
TOKEN_FILE=$DATA/token
SUMMARY=$DATA/summary.json
EXPORTD=$DATA/export
ARCHD=$DATA/archive
QUEUED=$DATA/queue
TMPD=$DATA/.tmp
REPO=${STUBGUARD_REPO:-xiaoxi-Sam/stubguard}
API=https://api.github.com
UA='User-Agent: StubGuard/0.2.2'

mkdir -p "$EXPORTD" "$ARCHD" "$QUEUED" "$TMPD"

getc()  { grep -m1 "^$1=" "$CFG" 2>/dev/null | cut -d= -f2-; }
getst() { grep -m1 "^$1=" "$DATA/state.prop" 2>/dev/null | cut -d= -f2-; }
setst() {
  k=$1; v=$2; f=$DATA/state.prop
  [ -f "$f" ] || : > "$f"
  grep -v "^$k=" "$f" > "$f.tmp" 2>/dev/null
  echo "$k=$v" >> "$f.tmp"
  mv "$f.tmp" "$f"
}
fp()    { grep -m1 '"device_fp"' "$SUMMARY" 2>/dev/null | cut -d'"' -f4; }
jstr()  { grep -o "\"$1\":[ ]*\"[^\"]*\"" "$2" 2>/dev/null | head -1 | sed 's/.*:[ ]*"//' | sed 's/"$//'; }
jbool() { grep -o "\"$1\":[ ]*[a-z]*" "$2" 2>/dev/null | head -1 | sed 's/.*:[ ]*//'; }
jnum()  { grep -o "\"$1\":[ ]*[0-9][0-9]*" "$2" 2>/dev/null | head -1 | sed 's/.*:[ ]*//'; }
b64()   { base64 -w0 "$1" 2>/dev/null || base64 "$1" | tr -d '\n'; }

code_msg() {
  case "$1" in
    200|201) echo ok ;;
    401) echo "token 无效或已过期（401）" ;;
    403) echo "令牌无此仓库写权限、或触发限流（403）" ;;
    404) echo "仓库不存在或无访问权限（404，私有仓库需令牌具备 repo 权限）" ;;
    409) echo "并发写冲突（409）" ;;
    422) echo "sha 不匹配或内容非法（422）" ;;
    *)   echo "http=$1" ;;
  esac
}

TOKEN=''
[ -s "$TOKEN_FILE" ] && TOKEN=$(cat "$TOKEN_FILE")

api() { # api METHOD PATH [DATA] [OUTFILE] -> 打印 http_code
  m=$1; p=$2; d=$3; o=${4:-$TMPD/out}
  if [ -n "$d" ]; then
    curl -m 20 -s -o "$o" -w '%{http_code}' -X "$m" "$API$p" \
      -H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" -H "$UA" -d "$d"
  else
    curl -m 20 -s -o "$o" -w '%{http_code}' -X "$m" "$API$p" \
      -H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" -H "$UA"
  fi
}

repo_check() {
  echo "--- repo check ---"
  echo "repo=$REPO"
  if [ -z "$TOKEN" ]; then
    echo "check=no-token：未配置 /data/adb/stubguard/token"
    return 1
  fi
  C=$(api GET "/repos/$REPO" '' "$TMPD/repo.json")
  case "$C" in
    200)
      FULL=$(jstr full_name "$TMPD/repo.json")
      PRIV=$(jbool private "$TMPD/repo.json")
      PUSH=$(jbool push "$TMPD/repo.json")
      echo "check=http$C repo=${FULL:-$REPO} private=${PRIV:-false} push_perm=${PUSH:-false}"
      [ "$PUSH" = "true" ] || { echo "check=fail：令牌对该仓库没有写权限（需 Contents: Read and write）"; return 1; }
      return 0 ;;
    401) echo "check=fail：$(code_msg 401)" ; return 1 ;;
    404) echo "check=fail：$(code_msg 404)" ; return 1 ;;
    *)   echo "check=fail：$(code_msg "$C")" ; return 1 ;;
  esac
}

# 把 $1 内容写入仓库 $2（自动取远端 sha 覆盖）
put_file() {
  src=$1; path=$2; msg=$3
  B=$(b64 "$src")
  R=$(api GET "/repos/$REPO/contents/$path" '' "$TMPD/sha.json")
  SHA=''
  [ "$R" = "200" ] && SHA=$(jstr sha "$TMPD/sha.json")
  PAY="$TMPD/payload.json"
  if [ -n "$SHA" ]; then
    printf '{"message":"%s","content":"%s","sha":"%s"}' "$msg" "$B" "$SHA" > "$PAY"
  else
    printf '{"message":"%s","content":"%s"}' "$msg" "$B" > "$PAY"
  fi
  api PUT "/repos/$REPO/contents/$path" "@$PAY" "$TMPD/put.json"
}

prune_archive() { # 只保留最近 30 份
  ls -1t "$ARCHD" 2>/dev/null | tail -n +31 | while read -r f; do rm -f "$ARCHD/$f"; done
}

build_index() { # 由本地 index.jsonl 生成合法 JSON 数组
  IDX=$TMPD/index.json
  { printf '['; tail -n 200 "$DATA/index.jsonl" 2>/dev/null | paste -sd, -; printf ']'; } > "$IDX"
  echo "$IDX"
}

push_once() {
  # 0) 自检
  repo_check || return 1

  TODAY=$(date +%Y-%m-%d)
  H=$(sha256sum "$SUMMARY" 2>/dev/null | cut -c1-16)
  [ -n "$H" ] || H=unknown
  NAME="summaries/$FP/$TODAY.json"

  # 1) 去重：同一天 + 同内容 hash → 跳过
  if [ "$STUBGUARD_FORCE" != "1" ] && [ "$(getst push_hash)" = "$TODAY:$H" ]; then
    echo "dedupe=skip：内容与上次一致（$TODAY/$H），不重复上传"
    echo "archive=$(getst push_archive)"
    return 0
  fi
  echo "dedupe=new：content_hash=$H"

  # 2) 归档（本地留档，供差异比对）
  A="$ARCHD/$TODAY-$FP-$H.json"
  cp "$SUMMARY" "$A" && echo "archive=$A"

  # 3) 上传当日摘要
  C=$(put_file "$SUMMARY" "$NAME" "stubguard summary $FP $TODAY")
  echo "upload=$NAME http=$C $(code_msg "$C")"
  case "$C" in
    200|201) ;;
    *)
      cp "$SUMMARY" "$QUEUED/$TODAY-$H.json" 2>/dev/null
      echo "queue=已入队 $QUEUED/$TODAY-$H.json（下一轮优先重试）"
      return 1 ;;
  esac

  # 4) latest 指针
  C2=$(put_file "$SUMMARY" "summaries/$FP/latest.json" "stubguard latest $FP")
  echo "latest=http$C2"

  # 5) 索引：本地 jsonl 累积 → summaries/<fp>/index.json
  ROUNDS=$(jnum rounds "$SUMMARY")
  CAND=$(jnum candidates "$SUMMARY")
  LINE="{\"date\":\"$TODAY\",\"file\":\"$TODAY.json\",\"hash\":\"$H\",\"rounds\":${ROUNDS:-0},\"candidates\":${CAND:-0},\"uploaded_at\":\"$(date '+%Y-%m-%dT%H:%M:%S')\"}"
  grep -q "\"hash\":\"$H\"" "$DATA/index.jsonl" 2>/dev/null || echo "$LINE" >> "$DATA/index.jsonl"
  IDX=$(build_index)
  C3=$(put_file "$IDX" "summaries/$FP/index.json" "stubguard index $FP")
  echo "index=summaries/$FP/index.json http=$C3 $(code_msg "$C3")"

  # 6) 记账
  setst push_hash "$TODAY:$H"
  setst push_date "$(date +%Y%m%d)"
  setst push_archive "$A"
  prune_archive
  return 0
}

retry_queue() {
  [ -d "$QUEUED" ] || return 0
  for f in "$QUEUED"/*.json; do
    [ -f "$f" ] || continue
    base=$(basename "$f" .json)
    d=${base%%-*}
    name="summaries/$FP/$d.json"
    C=$(put_file "$f" "$name" "stubguard summary $FP $d (retry)")
    echo "retry=$name http=$C $(code_msg "$C")"
    case "$C" in 200|201) rm -f "$f" ;; esac
  done
}

[ -f "$SUMMARY" ] || { echo "no summary yet（先跑一轮 guard.sh --once）"; exit 0; }

MODE=$(getc sync_mode)
case "$MODE" in local|export|push) ;; *) MODE=local ;; esac
[ -n "$STUBGUARD_MODE" ] && MODE=$STUBGUARD_MODE
FP=$(fp); [ -n "$FP" ] || FP=unknown

make_bundle() {
  name="stubguard-summary-$FP-$(date +%Y%m%d-%H%M%S).json"
  path="$EXPORTD/$name"
  cp "$SUMMARY" "$path"
  cp "$SUMMARY" "$ARCHD/$name" 2>/dev/null
  if [ -d /sdcard/Download ]; then
    cp "$SUMMARY" "/sdcard/Download/$name" 2>/dev/null && echo "/sdcard/Download/$name"
  fi
  echo "$path"
}

echo "mode=$MODE fp=$FP"

case "$1" in
  check) repo_check ; exit $? ;;
esac

case "$MODE" in
  local)
    echo "local：摘要只保留在本地 $SUMMARY，不对外发送"
    ;;
  export)
    echo "export：已生成摘要文件（脱敏，含设备指纹哈希、模式、计数、包名）"
    make_bundle
    ;;
  push)
    if [ ! -s "$TOKEN_FILE" ]; then
      echo "push 但未配置 token：已降级为生成本地摘要文件"
      echo "  配置方法：echo <个人访问令牌> > $TOKEN_FILE; chmod 600 $TOKEN_FILE"
      make_bundle
      exit 0
    fi
    retry_queue
    push_once
    ;;
esac
