#!/system/bin/sh
set -eu
MODDIR=${MODDIR:-${0%/*}}
case "${1:-}" in
    apply)
        [ "$#" -eq 3 ] || exit 64
        case "$2" in ''|*[!0-9]*) exit 64 ;; esac
        [ "$2" -ge 200 ] && [ "$2" -le 500 ] || exit 64
        case "$3" in 0|1) ;; *) exit 64 ;; esac
        ;;
    restore|status) [ "$#" -eq 1 ] || exit 64 ;;
    *) exit 64 ;;
esac
CLASSPATH="$MODDIR/SuperEcoTile.apk" exec app_process /system/bin com.antigravity.supereco.SideKeyTool "$@"
