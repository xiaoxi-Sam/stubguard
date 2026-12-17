#!/system/bin/sh
MODDIR=${0%/*}
sh "$MODDIR/scripts/guard.sh" --once
echo "--- status ---"
sh "$MODDIR/scripts/guard.sh" --status
