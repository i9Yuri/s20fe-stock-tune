#!/system/bin/sh
# This entry point accepts data over stdin, with no interpolation into commands.
set -eu
MODDIR=${MODDIR:-${0%/*}}
STATE=${TUNE_STATE_DIR:-/data/adb/s20fe-stock-tune-v5}
ROOT=${TUNE_SYS_ROOT:-}
CONFIG=$STATE/config.tsv
BATTERY=$ROOT/sys/class/power_supply/battery
PREFS=$ROOT/data/user/0/com.sec.android.app.camera/shared_prefs/com.sec.android.app.camera_preferences.xml
TAB=$(printf '\t')
DEFAULTS='eco	0
side_ms	230
side_screen	1
camera_boost	1
record_boost	1
qr_scan	1
wifi_roam	1
wifi_first	
wifi_second	
wifi_gain	12
charge_limit	100
viper	1
telemetry_block	1
dynamicspot_block	1
whatsapp_cleanup	0'

config() {
    if [ -f "$CONFIG" ]; then cat "$CONFIG"; else printf '%s\n' "$DEFAULTS"; fi
}

value() {
    awk -F '\t' -v key="$2" '$1 == key { print $2; exit }' "$1"
}

snapshot() {
    config
    printf 'module_version\t%s\n' "$(sed -n 's/^version=//p' "$MODDIR/module.prop")"
    wake=$(dumpsys power 2>/dev/null | sed -n 's/.*mWakefulness=\([A-Za-z]*\).*/\1/p' | head -1)
    screen=0
    profile='Deep Sleep'
    if [ "$wake" = Awake ]; then screen=1; profile='Stock Calibrado'; fi
    [ "$(getprop service.camera.rec.running)" != 1 ] || profile='Câmera 4K60'
    [ "$(getprop s20fe.super_eco)" != 1 ] || profile='Super Eco'
    printf 'profile\t%s\nscreen\t%s\n' "$profile" "$screen"
    emit powered "$ROOT/sys/class/power_supply/usb/online"
    for supply in ac wireless; do
        [ "$(cat "$ROOT/sys/class/power_supply/$supply/online" 2>/dev/null || :)" != 1 ] || printf 'powered\t1\n'
    done
    emit level "$BATTERY/capacity"
    emit current_ua "$BATTERY/batt_current_ua_now"
    emit voltage_uv "$BATTERY/voltage_now"
    emit temp_deci "$BATTERY/temp"
    emit charge_uah "$BATTERY/charge_counter"
    emit design_uah "$BATTERY/charge_full_design"
    emit fg_fullcapnom "$BATTERY/fg_fullcapnom"
    emit fg_asoc "$BATTERY/fg_asoc"
    emit battery_cycle "$BATTERY/battery_cycle"
    emit fg_cycle "$BATTERY/fg_cycle"
    emit charge_status "$BATTERY/status"
    emit status "$BATTERY/status"
    emit charge_limit_actual "$BATTERY/batt_full_capacity"
    if [ -r "$PREFS" ]; then
        printf 'qr_scan_supported\t1\n'
        sed -n 's/.*<string name="qr_code_detection">\([01]\)<\/string>.*/qr_scan_actual\t\1/p' "$PREFS"
    fi
    [ ! -r "$BATTERY/batt_full_capacity" ] || printf 'charge_limit_supported\t1\n'
    emit cpu_little_khz "$ROOT/sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq"
    emit cpu_big_khz "$ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_cur_freq"
    emit cpu_prime_khz "$ROOT/sys/devices/system/cpu/cpufreq/policy7/scaling_cur_freq"
    emit gpu_hz "$ROOT/sys/class/kgsl/kgsl-3d0/gpuclk"
    if [ "$screen" = 1 ]; then
        wifi=$(cmd wifi status 2>/dev/null || :)
        network=$(printf '%s\n' "$wifi" | sed -n 's/^Wifi is connected to "\(.*\)"$/\1/p' | head -1)
        if [ -z "$network" ]; then
            network=$(dumpsys connectivity 2>/dev/null | awk '
                /Active default network:/ { active=$NF }
                /NetworkAgentInfo/ && active != "" && index($0, "network{" active "}") {
                    if (match($0, /ni\{MOBILE\[[^]]+\]/)) print substr($0, RSTART+10, RLENGTH-11)
                    exit
                }
            ')
            [ -n "$network" ] || network='Sem rede ativa'
        fi
        printf 'network\t%s\n' "$network"
        printf '%s\n' "$wifi" | sed -n 's/.*RSSI: \(-[0-9]*\).*/wifi_rssi\t\1/p' | head -1
        [ ! -r "$ROOT/sys/kernel/debug/wakeup_sources" ] || awk '
            NR > 1 && $7 > 0 && $1 ~ /^[a-zA-Z0-9_:.@-]+$/ { print $7, $1 }
            ' "$ROOT/sys/kernel/debug/wakeup_sources" | sort -nr | head -10 | awk '
            BEGIN { printf "wake_sources\t" }
            { printf "%s%s:%s", (NR > 1 ? ";" : ""), $2, $1 }
            END { printf "\n" }'
    fi
    emit cleanup_bytes "$STATE/cleanup_bytes"
    emit side_apply_status "$STATE/side_apply_status"
    printf 'telemetry_status\t%s\n' "$(config | awk -F '\t' '
        $1=="telemetry_block" { print ($2==1 ? "Bloqueio solicitado" : "Sem novos bloqueios pelo módulo") }')"
    if [ "$(getprop persist.bluetooth.a2dp_offload.disabled)" = true ]; then
        printf 'viper_property\t1\n'
    else
        printf 'viper_property\t0\n'
    fi
    if [ -r "$MODDIR/optimizer.log" ]; then
        tail -15 "$MODDIR/optimizer.log" | tr '\t' ' ' | sed 's/^/module_log\t/'
    fi
}

emit() {
    [ -r "$2" ] || return 0
    raw=$(cat "$2" 2>/dev/null) || return 0
    [ -n "$raw" ] || return 0
    printf '%s\t%s\n' "$1" "$raw"
}

set_limit() {
    [ -w "$BATTERY/batt_full_capacity" ] || return 1
    echo "$1" > "$BATTERY/batt_full_capacity" &&
        [ "$(cat "$BATTERY/batt_full_capacity")" = "$1" ]
}

set_qr() {
    # Samsung creates the preference file on the first camera launch.
    [ -e "$PREFS" ] || return 0
    [ -f "$PREFS" ] && [ ! -L "$PREFS" ] &&
        grep -q '<string name="qr_code_detection">[01]</string>' "$PREFS" || return 1
    [ "$(sed -n 's/.*<string name="qr_code_detection">\([01]\)<\/string>.*/\1/p' "$PREFS")" != "$1" ] || return 0
    am force-stop --user 0 com.sec.android.app.camera || return 1
    p=$(mktemp "$PREFS.tune.XXXXXX") || return 1
    if cp -p "$PREFS" "$p" &&
        sed 's|<string name="qr_code_detection">[01]</string>|<string name="qr_code_detection">'"$1"'</string>|' "$PREFS" > "$p" &&
        grep -q "<string name=\"qr_code_detection\">$1</string>" "$p" &&
        mv -f "$p" "$PREFS"; then
        restorecon "$PREFS" >/dev/null 2>&1 || :
        return 0
    fi
    rm -f "$p"
    return 1
}

set_eco() {
    state=off
    [ "$1" != 1 ] || state=on
    [ "$(sh "$MODDIR/super_eco.sh" status)" != "$1" ] || return 0
    sh "$MODDIR/super_eco.sh" "$state" >/dev/null &&
        [ "$(sh "$MODDIR/super_eco.sh" status)" = "$1" ]
}

set_viper() {
    wanted=false
    [ "$1" != 1 ] || wanted=true
    property=persist.bluetooth.a2dp_offload.disabled
    [ "$(getprop "$property")" != "$wanted" ] || return 0
    if command -v resetprop >/dev/null 2>&1; then
        resetprop -p "$property" "$wanted" || return 1
    else
        setprop "$property" "$wanted" || return 1
    fi
    [ "$(getprop "$property")" = "$wanted" ]
}

set_roam() {
    if [ "$1" = 1 ]; then
        cmd wifi set-network-selection-config disabled disabled -a 1 >/dev/null
    else
        cmd wifi set-network-selection-config enabled enabled -a 0 >/dev/null
    fi
}

set_dynamicspot() {
    uid=$(pm list packages -U com.jamworks.dynamicspot | awk '
        $1=="package:com.jamworks.dynamicspot" && $2 ~ /^uid:[0-9]+$/ {
            sub(/^uid:/,"",$2); print $2; exit
        }')
    [ -n "$uid" ] || return 0
    for family in iptables ip6tables; do
        if [ "$1" = 1 ]; then
            if ! "$family" -w 2 -C OUTPUT -m owner --uid-owner "$uid" -m comment --comment s20fe-stock-tune -j DROP 2>/dev/null; then
                "$family" -w 2 -I OUTPUT -m owner --uid-owner "$uid" -m comment --comment s20fe-stock-tune -j DROP || return 1
            fi
        else
            if "$family" -w 2 -C OUTPUT -m owner --uid-owner "$uid" -m comment --comment s20fe-stock-tune -j DROP 2>/dev/null; then
                "$family" -w 2 -D OUTPUT -m owner --uid-owner "$uid" -m comment --comment s20fe-stock-tune -j DROP || return 1
            fi
        fi
        # Remove exact legacy rule once its replacement exists, or when disabling.
        if "$family" -w 2 -C OUTPUT -m owner --uid-owner "$uid" -j DROP 2>/dev/null; then
            "$family" -w 2 -D OUTPUT -m owner --uid-owner "$uid" -j DROP || return 1
        fi
    done
}

test_side() {
    node=$(getevent -pl | awk '
        /^add device/ { path=$NF }
        /KEY_POWER/ && path ~ /^\/dev\/input\/event[0-9]+$/ { print path; exit }
    ')
    [ -n "$node" ] || { echo 'Botão lateral indisponível' >&2; return 1; }
    timeout 8 getevent -lt "$node" | awk '
        /KEY_POWER[[:space:]]+DOWN/ { started=$2 }
        /KEY_POWER[[:space:]]+UP/ && started {
            printf "Pressão física: %.0f ms.\n", ($2-started)*1000
            found=1; exit
        }
        END { if (!found) print "Nenhum toque completo em 8 segundos." }
    '
}

set_side() {
    [ -x "$MODDIR/side_key.sh" ] || return 1
    status=$(sh "$MODDIR/side_key.sh" apply "$1" "$2") || return 1
    printf '%s\n' "${status#side_apply_status=}" > "$STATE/side_apply_status"
}

apply() {
    umask 077
    mkdir -p "$STATE"
    chmod 700 "$STATE"
    exec 9>"$STATE/apply.lock"
    flock -xn 0 <&9 || { echo 'Outra configuração está em andamento' >&2; return 1; }
    tmp=$(mktemp -d "$STATE/apply.XXXXXX") || return 1
    trap 'rm -f "$tmp/previous" "$tmp/request" "$tmp/next"; rmdir "$tmp"' EXIT
    trap 'exit 1' HUP INT TERM
    config > "$tmp/previous"
    head -c 4097 > "$tmp/request"
    [ "$(wc -c < "$tmp/request")" -le 4096 ] || return 1
    awk -F '\t' -v OFS='\t' '
        FNR == NR { allowed[$1]=1; old[$1]=$2; order[++n]=$1; next }
        NF != 2 || !($1 in allowed) || $1 in request || $2 ~ /[[:cntrl:]]/ { invalid=1; next }
        { request[$1]=$2 }
        END {
            if (invalid) exit 1
            for (i=1;i<=n;i++) {
                k=order[i]; v=k in request ? request[k] : old[k]
                if (k ~ /^(wifi_first|wifi_second)$/) { if (length(v)>32) exit 1 }
                else if (k ~ /^(side_ms|charge_limit|wifi_gain)$/) {
                    if (v !~ /^[0-9]+$/ || length(v)>4) exit 1;
                    if (k=="side_ms" && (v<200 || v>1000)) exit 1
                    if (k=="charge_limit" && (v<20 || v>100)) exit 1
                    if (k=="wifi_gain" && (v<3 || v>35)) exit 1
                    v+=0
                } else if (v !~ /^[01]$/) exit 1
                final[k]=v
            }
            if (final["wifi_first"]!="" && final["wifi_first"]==final["wifi_second"]) exit 1
            for (i=1;i<=n;i++) { k=order[i]; print k, final[k] }
        }
        ' "$tmp/previous" "$tmp/request" > "$tmp/next" ||
        { echo 'Configuração inválida' >&2; return 1; }

    apply_changes "$tmp/next" "$tmp/previous" || {
        apply_changes "$tmp/previous" "$tmp/next" >&2 || :
        echo 'Falha ao reaplicar os ajustes' >&2
        return 1
    }
    mv -f "$tmp/next" "$CONFIG"
}

apply_changes() {
    target=$1
    previous=$2
    for entry in charge_limit qr_scan eco viper wifi_roam dynamicspot_block; do
        new=$(value "$target" "$entry")
        if [ "$new" != "$(value "$previous" "$entry")" ]; then
            case "$entry" in
                charge_limit) set_limit "$new" || return 1 ;;
                qr_scan) set_qr "$new" || return 1 ;;
                eco) set_eco "$new" || return 1 ;;
                viper) set_viper "$new" || return 1 ;;
                wifi_roam) set_roam "$new" || return 1 ;;
                dynamicspot_block) set_dynamicspot "$new" || return 1 ;;
            esac
        fi
    done
    side=$(value "$target" side_ms)
    guard=$(value "$target" side_screen)
    if [ "$side" != "$(value "$previous" side_ms)" ] || [ "$guard" != "$(value "$previous" side_screen)" ]; then
        set_side "$side" "$guard" || return 1
    fi
}

reapply() {
    [ -f "$CONFIG" ] || return 0
    charge=$(value "$CONFIG" charge_limit)
    if [ -w "$BATTERY/batt_full_capacity" ] && [ -n "$charge" ]; then set_limit "$charge" || return 1; fi
    qr=$(value "$CONFIG" qr_scan)
    [ ! -f "$PREFS" ] || set_qr "$qr" || return 1
    set_eco "$(value "$CONFIG" eco)" || return 1
    set_viper "$(value "$CONFIG" viper)" || return 1
    set_roam "$(value "$CONFIG" wifi_roam)" || return 1
    set_dynamicspot "$(value "$CONFIG" dynamicspot_block)"
}

case "${1:-}" in
    get) config | awk -F '\t' -v key="${2:-}" '$1 == key { print $2; exit }' ;;
    snapshot) snapshot ;;
    settings) config ;;
    apply) apply ;;
    reapply) reapply ;;
    saved-networks)
        cmd wifi list-networks | sed -n 's/^[[:space:]]*[0-9][0-9]*[[:space:]]\{2,\}\(.*[^[:space:]]\)[[:space:]]\{2,\}[^[:space:]].*$/\1/p' | sort -u
        ;;
    restart-mobile)
        [ "$(settings get global mobile_data)" = 1 ] || { echo 'Dados móveis estão desativados' >&2; exit 1; }
        trap 'svc data enable >/dev/null 2>&1' EXIT
        svc data disable
        sleep 2
        svc data enable
        [ "$(settings get global mobile_data)" = 1 ]
        ;;
    test-side) test_side ;;
    firewall) set_dynamicspot "$(config | awk -F '\t' '$1=="dynamicspot_block"{print $2; exit}')" ;;
    *) echo 'Operação indisponível' >&2; exit 2 ;;
esac
