#!/system/bin/sh
# Summary sync: 默认只写本地；只有在 config.prop 里
#   upload_consent=1 且 sync_enabled=1 且存在 token 文件时才推送
# 维护者/作者设备由 rules/maintainers.txt 指纹自动授权（见 guard.sh）
MODDIR=${0%/*}
MODDIR=${MODDIR%/scripts}
DATA=/data/adb/stubguard
CFG=$DATA/config.prop
TOKEN_FILE=$DATA/token
SUMMARY=$DATA/summary.json

getc() { grep -m1 "^$1=" "$CFG" 2>/dev/null | cut -d= -f2-; }

[ -f "$SUMMARY" ] || { echo "no summary yet"; exit 0; }

if [ "$(getc upload_consent)" != "1" ] || [ "$(getc sync_enabled)" != "1" ]; then
  echo "sync skipped: consent=$(getc upload_consent) enabled=$(getc sync_enabled)"
  exit 0
fi

if [ ! -s "$TOKEN_FILE" ]; then
  echo "sync pending: no token at $TOKEN_FILE (摘要已留在本地)"
  exit 0
fi

REPO=$(getc repo); [ -n "$REPO" ] || REPO="xiaoxi-Sam/stubguard"
TOKEN=$(cat "$TOKEN_FILE")
NAME="summaries/$(date +%Y%m%d%H%M%S).json"

B64=$(base64 -w0 "$SUMMARY" 2>/dev/null || base64 "$SUMMARY" | tr -d '\n')

curl -m 20 -s -o /dev/null -w "http=%{http_code}\n" \
  -X PUT "https://api.github.com/repos/$REPO/contents/$NAME" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Accept: application/vnd.github+json" \
  -d "{\"message\":\"summary $(date '+%Y-%m-%dT%H:%M:%S')\",\"content\":\"$B64\"}"
