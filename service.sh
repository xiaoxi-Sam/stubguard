#!/system/bin/sh
MODDIR=${0%/*}
while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done
sleep 45
exec sh "$MODDIR/scripts/guard.sh" --daemon
