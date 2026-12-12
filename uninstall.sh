#!/system/bin/sh
MODDIR=${0%/*}

if [ -f "$MODDIR/super_eco.state" ] && [ "$(cat "$MODDIR/super_eco.state" 2>/dev/null)" = "1" ]; then
    sh "$MODDIR/super_eco.sh" off >/dev/null 2>&1 || true
fi

if [ -f "$MODDIR/wifi_roam.pid" ]; then
    WPID=$(cat "$MODDIR/wifi_roam.pid" 2>/dev/null)
    [ -n "$WPID" ] && kill "$WPID" 2>/dev/null || true
fi
rm -f "$MODDIR/wifi_roam.pid" "$MODDIR/wifi_roam.streak"

pm uninstall com.antigravity.supereco >/dev/null 2>&1 || true
