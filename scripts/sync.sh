#!/system/bin/sh
# 摘要上报：单一开关 sync_mode = local | export | push
#   local  : 只写 /data/adb/stubguard/summary.json，不外发（默认）
#   export : 生成本地上报包（脱敏），用户自己分享，无需 GitHub 账号
#   push   : 直接推送维护者仓库（需 /data/adb/stubguard/token）
# 未知或未配置时按 local 处理，绝不静默外发。
MODDIR=${0%/*}
MODDIR=${MODDIR%/scripts}
DATA=/data/adb/stubguard
CFG=$DATA/config.prop
TOKEN_FILE=$DATA/token
SUMMARY=$DATA/summary.json
EXPORTD=$DATA/export
REPO=${STUBGUARD_REPO:-xiaoxi-Sam/stubguard}

getc() { grep -m1 "^$1=" "$CFG" 2>/dev/null | cut -d= -f2-; }
fp()   { grep -m1 '"device_fp"' "$SUMMARY" 2>/dev/null | cut -d'"' -f4; }

[ -f "$SUMMARY" ] || { echo "no summary yet"; exit 0; }
mkdir -p "$EXPORTD"

MODE=$(getc sync_mode)
case "$MODE" in local|export|push) ;; *) MODE=local ;; esac
[ -n "$STUBGUARD_MODE" ] && MODE=$STUBGUARD_MODE   # 允许一次性指定，不改配置
FP=$(fp); [ -n "$FP" ] || FP=unknown

make_bundle() {
  name="stubguard-summary-$FP-$(date +%Y%m%d-%H%M%S).json"
  path="$EXPORTD/$name"
  cp "$SUMMARY" "$path"
  # 顺手放到可分享的位置（Download 目录），失败不影响主流程
  if [ -d /sdcard/Download ]; then
    cp "$SUMMARY" "/sdcard/Download/$name" 2>/dev/null && echo "/sdcard/Download/$name"
  fi
  echo "$path"
}

case "$MODE" in
  local)
    echo "mode=local：摘要只保留在本地 $SUMMARY，不对外发送"
    ;;
  export)
    echo "mode=export：已生成上报包（脱敏，含设备指纹哈希、模式、计数、包名）"
    make_bundle
    ;;
  push)
    if [ ! -s "$TOKEN_FILE" ]; then
      echo "mode=push 但未配置 token：已降级为生成本地上报包"
      echo "  配置方法：echo <个人访问令牌> > $TOKEN_FILE; chmod 600 $TOKEN_FILE"
      make_bundle
      exit 0
    fi
    TOKEN=$(cat "$TOKEN_FILE")
    NAME="summaries/$FP/$(date +%Y-%m-%d).json"
    B64=$(base64 -w0 "$SUMMARY" 2>/dev/null || base64 "$SUMMARY" | tr -d '\n')
    # 已存在同日文件则先取 sha 覆盖，避免 422
    SHA=$(curl -m 15 -s -H "Authorization: Bearer $TOKEN" \
           "https://api.github.com/repos/$REPO/contents/$NAME" \
           | grep -m1 '"sha"' | cut -d'"' -f4)
    if [ -n "$SHA" ]; then
      CODE=$(curl -m 20 -s -o /dev/null -w "%{http_code}" -X PUT \
        "https://api.github.com/repos/$REPO/contents/$NAME" \
        -H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" \
        -d "{\"message\":\"summary $FP $(date +%Y-%m-%d)\",\"content\":\"$B64\",\"sha\":\"$SHA\"}")
    else
      CODE=$(curl -m 20 -s -o /dev/null -w "%{http_code}" -X PUT \
        "https://api.github.com/repos/$REPO/contents/$NAME" \
        -H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" \
        -d "{\"message\":\"summary $FP $(date +%Y-%m-%d)\",\"content\":\"$B64\"}")
    fi
    case "$CODE" in
      200|201) echo "mode=push：已推送 $REPO/$NAME（http=$CODE）" ;;
      401|403) echo "mode=push 失败：token 无效或无仓库写权限（http=$CODE）" ;;
      *)       echo "mode=push 失败：http=$CODE（摘要仍保留在本地）" ;;
    esac
    ;;
esac
