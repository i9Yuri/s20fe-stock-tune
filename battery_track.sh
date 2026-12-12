#!/system/bin/sh
set -eu
BATTERY=/sys/class/power_supply/battery
send_sample() {
    local screen powered usb ac wireless row key node val wake
    screen=0
    if dumpsys power | grep -q 'mWakefulness=Awake'; then screen=1; fi
    [ "${1:-event}" != periodic ] || [ "$screen" = 1 ] || return 0
    powered=0
    for node in usb ac wireless; do
        if [ "$(cat "/sys/class/power_supply/$node/online" 2>/dev/null || :)" = 1 ]; then
            powered=1
        fi
    done
    row=$(printf 'screen\t%s\npowered\t%s\n' "$screen" "$powered")
    for key in 'level capacity' 'current_ua batt_current_ua_now' 'voltage_uv voltage_now' \
        'temp_deci temp' 'charge_uah charge_counter' 'design_uah charge_full_design' \
        'fg_fullcapnom fg_fullcapnom' 'fg_asoc fg_asoc' 'battery_cycle battery_cycle' 'fg_cycle fg_cycle' 'status status'
    do
        node=${key#* }
        val=$(cat "$BATTERY/$node" 2>/dev/null) || continue
        row="$row
$(printf '%s\t%s' "${key%% *}" "$val")"
    done
    if [ "${1:-event}" = screen ]; then
        wake=$(awk 'NR > 1 && $7 > 0 && $1 ~ /^[a-zA-Z0-9_:.@-]+$/ {print $7, $1}' /sys/kernel/debug/wakeup_sources 2>/dev/null |
            sort -nr | head -30 | awk '{printf "%s%s=%s", (NR == 1 ? "" : ";"), $2, $1}')
        row="$row
$(printf 'wake_sources\t%s' "$wake")"
    fi
    am broadcast --user 0 -n com.antigravity.supereco/.BatterySampleReceiver \
        -a com.antigravity.supereco.BATTERY_SAMPLE --es snapshot "$row" --es cause "${1:-event}" >/dev/null 2>&1
}
case "${1:-}" in
    sample) send_sample periodic ;;
    watch)
        send_sample boot || :
        # The event stream blocks without timers. Level changes are sampled by the awake maintenance loop.
        logcat -b events -T 1 -v brief -s power_screen_state:I battery_status:I |
            while IFS= read -r event; do
                case "$event" in
                    *power_screen_state*) send_sample screen || : ;;
                    *battery_status*) send_sample event || : ;;
                esac
            done ;;
    *) exit 64 ;;
esac
