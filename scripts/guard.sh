#!/system/bin/sh
# StubGuard main guard script (POSIX/mksh only, no bashisms)
MODDIR=${0%/*}
MODDIR=${MODDIR%/scripts}
DATA=/data/adb/stubguard
CFG=$DATA/config.prop
STATE=$DATA/state.prop
LOGD=$DATA/log
RULES=$MODDIR/rules
YH_LIST=/data/adb/YH/YH_YC/pkg/QT_packages.txt

log() { echo "[$(date '+%H:%M:%S')] $*"; }

ensure() {
  mkdir -p "$DATA" "$LOGD" "$DATA/export"
  if [ ! -f "$CFG" ]; then
    cat > "$CFG" <<'EOF'
mode=observe
interval_min=5
auto_after_min=1440
sync_mode=local
maintainer_auto=1
use_hma=1
use_yh=0
EOF
  fi
  # 从旧版双开关迁移到单一上报方式：local / export / push
  if ! grep -q '^sync_mode=' "$CFG" 2>/dev/null; then
    if [ "$(getc upload_consent)" = "1" ] && [ "$(getc sync_enabled)" = "1" ]; then
      if [ -s "$DATA/token" ]; then setc sync_mode push; else setc sync_mode export; fi
    else
      setc sync_mode local
    fi
  fi
  if [ ! -f "$STATE" ]; then
    {
      echo "since=$(date +%s)"
      echo "hash="
      echo "rounds=0"
    } > "$STATE"
  fi
  [ -f "$LOGD/cand-last.txt" ] || : > "$LOGD/cand-last.txt"
}

getc() { grep -m1 "^$1=" "$CFG" 2>/dev/null | cut -d= -f2-; }
setc() {
  if grep -q "^$1=" "$CFG" 2>/dev/null; then
    sed -i "s|^$1=.*|$1=$2|" "$CFG"
  else
    echo "$1=$2" >> "$CFG"
  fi
}
gets() { grep -m1 "^$1=" "$STATE" 2>/dev/null | cut -d= -f2-; }
sets() {
  if grep -q "^$1=" "$STATE" 2>/dev/null; then
    sed -i "s|^$1=.*|$1=$2|" "$STATE"
  else
    echo "$1=$2" >> "$STATE"
  fi
}

devfp() {
  ( getprop ro.serialno; getprop ro.product.device; settings get secure android_id ) \
    | sha256sum | cut -c1-16
}

# 隐藏清单来源：默认只取 HMA-OSS scope（真正对检测端不可见的包）
# 月虹清单默认不取（它包含大量正常可见应用，会让候选膨胀）
pkgs_all() {
  if [ "$(getc use_yh)" = "1" ] && [ -f "$YH_LIST" ]; then
    sed -e 's/#.*//' -e 's/[[:space:]]//g' "$YH_LIST"
  fi
  if [ -f "$RULES/extra.txt" ]; then
    sed -e 's/#.*//' -e 's/[[:space:]]//g' "$RULES/extra.txt"
  fi
  if [ "$(getc use_hma)" = "1" ]; then
    for f in /data/misc/hide_my_applist_*/config.json; do
      [ -f "$f" ] || continue
      grep -oE '"[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+"' "$f" | tr -d '"'
    done
  fi
}

excl_list() {
  if [ -f "$RULES/exclude.txt" ]; then
    sed -e 's/#.*//' -e 's/[[:space:]]//g' "$RULES/exclude.txt"
  fi
}

scan() {
  : > "$DATA/cand.tmp"
  EXCL=" $(excl_list | tr '\n' ' ') "
  pkgs_all | sort -u | while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$EXCL" in *" $p "*) continue ;; esac
    for c in data media obb; do
      d=/data/media/0/Android/$c/$p
      [ -d "$d" ] || continue
      n=$(ls -A "$d" 2>/dev/null | wc -l)
      [ "$n" -eq 0 ] || continue
      echo "$c:$p" >> "$DATA/cand.tmp"
    done
  done
  sed -i '/^$/d' "$DATA/cand.tmp" 2>/dev/null
}

# 只删空目录，删前二次确认为空
do_clean() {
  n=0
  DL=$LOGD/deleted-$(date +%Y%m%d).log
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    c=${line%%:*}
    p=${line#*:}
    d=/data/media/0/Android/$c/$p
    [ -d "$d" ] || continue
    [ "$(ls -A "$d" 2>/dev/null | wc -l)" -eq 0 ] || continue
    if rm -rf "$d" 2>/dev/null; then
      n=$((n + 1))
      echo "$(date '+%Y-%m-%d %H:%M:%S') $c $p" >> "$DL"
    fi
  done < "$DATA/cand.tmp"
  echo "$n"
}

write_summary() {
  # 脱敏摘要：只含设备指纹(哈希)、模式、计数、包名，不含序列号/账户/路径以外的信息
  {
    echo "{"
    echo "  \"schema\": \"stubguard-summary/1\","
    echo "  \"device_fp\": \"$(devfp)\","
    echo "  \"generated\": \"$(date '+%Y-%m-%dT%H:%M:%S')\","
    echo "  \"mode\": \"$(getc mode)\","
    echo "  \"rounds\": $(gets rounds),"
    echo "  \"candidates\": $(wc -l < "$DATA/cand.tmp"),"
    echo "  \"packages\": ["
    cut -d: -f2 "$DATA/cand.tmp" | sort -u | awk '{printf "    \"%s\",\n", $0}' | sed '$ s/,$//'
    echo "  ]"
    echo "}"
  } > "$DATA/summary.json"
}

round() {
  ensure
  mode=$(getc mode); [ -n "$mode" ] || mode=observe
  auto=$(getc auto_after_min); [ -n "$auto" ] || auto=1440

  # 维护者/作者设备：有令牌时自动置为直推；没有令牌不动用户选择，避免“选了直推却推不出去”
  if [ "$(getc maintainer_auto)" = "1" ] && [ -f "$RULES/maintainers.txt" ] \
     && grep -qx "$(devfp)" "$RULES/maintainers.txt" 2>/dev/null; then
    if [ -s "$DATA/token" ]; then
      [ "$(getc sync_mode)" = "push" ] || setc sync_mode push
    fi
  fi

  scan
  h=$(sha256sum "$DATA/cand.tmp" 2>/dev/null | cut -c1-12)
  ph=$(gets hash); since=$(gets since); rounds=$(gets rounds)
  now=$(date +%s)
  [ -n "$since" ] || { since=$now; sets since "$now"; }
  if [ "$h" != "$ph" ]; then
    since=$now; sets since "$now"; sets hash "$h"
  fi
  cand=$(wc -l < "$DATA/cand.tmp")
  stable=$(( now - since ))

  if [ "$mode" = observe ]; then
    need=$(( auto * 60 ))
    if [ "$cand" -gt 0 ] && [ "$stable" -ge "$need" ]; then
      setc mode armed
      mode=armed
      log "候选集合稳定 ${stable}s ≥ ${need}s，自动进入 armed"
    fi
  fi

  del=0
  if [ "$mode" = armed ]; then
    del=$(do_clean)
    log "armed 轮次完成：候选 $cand，删除 $del"
  else
    log "mode=$mode 轮次完成：候选 $cand，未执行删除"
  fi

  rounds=$(( rounds + 1 ))
  sets rounds "$rounds"
  printf '{"ts":"%s","mode":"%s","cand":%s,"del":%s,"hash":"%s","stable_s":%s}\n' \
    "$(date '+%Y-%m-%dT%H:%M:%S')" "$mode" "$cand" "$del" "$h" "$stable" \
    >> "$LOGD/$(date +%Y-%m-%d).jsonl"
  [ "$cand" -gt 0 ] && cp "$DATA/cand.tmp" "$LOGD/cand-last.txt"
  write_summary

  # 自动直推：仅在 sync_mode=push 且有 token 时，每天推送一次（同一天只推一条）
  if [ "$(getc sync_mode)" = "push" ] && [ -s "$DATA/token" ]; then
    today=$(date +%Y%m%d)
    if [ "$(gets push_date)" != "$today" ]; then
      sh "$MODDIR/scripts/sync.sh" > /dev/null 2>&1
      sets push_date "$today"
    fi
  fi
}

status() {
  ensure
  cand=$(wc -l < "$DATA/cand.tmp" 2>/dev/null || echo 0)
  echo "device_fp=$(devfp)"
  echo "mode=$(getc mode)"
  echo "rounds=$(gets rounds)"
  echo "stable_s=$(( $(date +%s) - $(gets since) ))"
  echo "auto_after_min=$(getc auto_after_min)"
  echo "interval_min=$(getc interval_min)"
  echo "sync_mode=$(getc sync_mode)"
  echo "token_present=$([ -s "$DATA/token" ] && echo 1 || echo 0)"
  echo "export_dir=$DATA/export"
  echo "use_hma=$(getc use_hma)"
  echo "use_yh=$(getc use_yh)"
  echo "candidates=$cand"
  echo "--- candidates ---"
  cat "$DATA/cand.tmp" 2>/dev/null
  echo "--- last rounds ---"
  tail -n 8 "$LOGD/$(date +%Y-%m-%d).jsonl" 2>/dev/null
}

case "$1" in
  --daemon)
    ensure
    while true; do
      round
      iv=$(getc interval_min); [ -n "$iv" ] || iv=5
      sleep $(( iv * 60 ))
    done
    ;;
  --once)
    round
    ;;
  --clean-now)
    ensure; scan; mode=$(getc mode)
    n=$(do_clean)
    printf '{"ts":"%s","mode":"manual-clean","cand":%s,"del":%s}\n' \
      "$(date '+%Y-%m-%dT%H:%M:%S')" "$(wc -l < "$DATA/cand.tmp")" "$n" \
      >> "$LOGD/$(date +%Y-%m-%d).jsonl"
    echo "manual clean done, deleted=$n"
    ;;
  --set-mode)
    ensure
    case "$2" in
      observe|armed|manual|off) setc mode "$2"; echo "mode=$2" ;;
      *) echo "bad mode: $2 (observe|armed|manual|off)"; exit 2 ;;
    esac
    ;;
  --set)
    ensure
    case "$2" in
      auto_after_min|interval_min|upload_consent|sync_enabled|use_hma|use_yh|maintainer_auto)
        setc "$2" "$3"; echo "$2=$3" ;;
      sync_mode)
        case "$3" in
          local|export|push) setc sync_mode "$3"; echo "sync_mode=$3" ;;
          *) echo "bad sync_mode: $3 (local|export|push)"; exit 2 ;;
        esac
        ;;
      *) echo "bad key: $2"; exit 2 ;;
    esac
    ;;
  --status)
    status
    ;;
  *)
    echo "usage: guard.sh --once | --daemon | --clean-now | --status | --set-mode <observe|armed|manual|off> | --set <key> <value>"
    ;;
esac
