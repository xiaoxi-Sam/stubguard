#!/system/bin/sh
# 卸载时保留日志（便于事后核对），只清理运行状态与配置
rm -f /data/adb/stubguard/config.prop /data/adb/stubguard/state.prop /data/adb/stubguard/cand.tmp
exit 0
