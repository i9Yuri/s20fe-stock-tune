#!/system/bin/sh
# Sentinela inteligente de troca automatica de Wi-Fi (S20 FE)
# Alterna automaticamente entre 'brisa-1082152' (sala) e 'Bomb-0k72u87' (quarto)
# quando a tela esta ligada e a outra rede oferece ganho de sinal.

MODDIR=${MODDIR:-${0%/*}}
LOGFILE="$MODDIR/optimizer.log"
WIFI_CONFIG_STORE=${WIFI_CONFIG_STORE:-/data/misc/apexdata/com.android.wifi/WifiConfigStore.xml}
STREAK_FILE=${STREAK_FILE:-"$MODDIR/wifi_roam.streak"}
TUNE_CONFIG=${TUNE_STATE_DIR:-/data/adb/s20fe-stock-tune-v5}/config.tsv

SSID_1=""
SSID_2=""
WEAK_RSSI=-62
EMERGENCY_RSSI=-74
SLOW_RSSI=-60
SLOW_LINK_MBPS=30
MIN_GAIN=12
EMERGENCY_GAIN=10
STREAK_REQUIRED=2
CHECK_INTERVAL=${CHECK_INTERVAL:-10}
SLEEP_INTERVAL=${SLEEP_INTERVAL:-30}
SCAN_WAIT=${SCAN_WAIT:-5}
VERIFY_WAIT=${VERIFY_WAIT:-8}
COOLDOWN_WAIT=${COOLDOWN_WAIT:-30}

log_wifi() {
    echo "[$(date "+%Y-%m-%d %H:%M:%S")] [WIFI-ROAM] $1" >> "$LOGFILE"
}

get_best_rssi() {
    local target_ssid="$1"
    local scan_out="$2"
    local max_age="$3"
    printf '%s\n' "$scan_out" | TUNE_SSID="$target_ssid" awk -v max_age="$max_age" '
        $4 !~ /^>/ && ($4 + 0) <= max_age {
            label = $0
            sub(/^[[:space:]]*[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+/, "", label)
            sub(/[[:space:]][[:space:]]+\[[^[:space:]]+\][[:space:]]*$/, "", label)
            if (label != ENVIRON["TUNE_SSID"]) next
            split($3, a, "(")
            rssi = a[1] + 0
            if (best == "" || rssi > best) best = rssi
        }
        END { print best }
    '
}

decode_xml() {
    echo "$1" | sed \
        -e 's/&quot;/"/g' \
        -e 's/&apos;/'"'"'/g' \
        -e 's/&lt;/</g' \
        -e 's/&gt;/>/g' \
        -e 's/&amp;/\&/g'
}

# Retorna "<sec_type>|<psk_xml>" para o SSID exato no WifiConfigStore.xml
get_saved_creds() {
    local target_ssid="$1"
    [ -r "$WIFI_CONFIG_STORE" ] || return 1
    xml_ssid=$(printf '%s' "$target_ssid" | sed -e 's/\&/\&amp;/g' -e 's/"/\&quot;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g')
    TUNE_SSID="$xml_ssid" awk '
        /<WifiConfiguration>/ { match_ssid=0; sec="wpa2"; psk="" }
        index($0, "<string name=\"SSID\">&quot;" ENVIRON["TUNE_SSID"] "&quot;</string>") > 0 { match_ssid=1 }
        /<string name="ConfigKey">/ {
            if (index($0, "SAE</string>") > 0) sec="wpa3"
            else if (index($0, "NONE</string>") > 0) sec="open"
            else sec="wpa2"
        }
        /<string name="PreSharedKey">&quot;.*&quot;<\/string>/ {
            n = split($0, a, "&quot;")
            if (n >= 3) psk = a[2]
        }
        /<\/WifiConfiguration>/ {
            if (match_ssid && (sec == "open" || psk != "")) {
                print sec "|" psk
                exit
            }
        }
    ' "$WIFI_CONFIG_STORE"
}

connect_saved_ssid() {
    local target_ssid="$1"
    local creds sec psk_raw psk result
    creds=$(get_saved_creds "$target_ssid")
    [ -z "$creds" ] && return 1
    sec=$(printf '%s\n' "$creds" | cut -d'|' -f1)
    psk_raw=$(printf '%s\n' "$creds" | cut -d'|' -f2-)
    if [ "$sec" = "open" ]; then
        result=$(cmd wifi connect-network "$target_ssid" open 2>/dev/null)
    else
        psk=$(decode_xml "$psk_raw")
        result=$(cmd wifi connect-network "$target_ssid" "$sec" "$psk" 2>/dev/null)
    fi
    if printf '%s\n' "$result" | grep -qi 'Connection failed'; then
        return 1
    fi

    local remaining="$VERIFY_WAIT" status
    while :; do
        status=$(cmd wifi status 2>/dev/null)
        if printf '%s\n' "$status" | grep -Fxq "Wifi is connected to \"$target_ssid\"" &&
            printf '%s\n' "$status" | grep -q 'Supplicant state: COMPLETED'; then
            return 0
        fi
        [ "$remaining" -gt 0 ] || return 1
        sleep 1
        remaining=$((remaining - 1))
    done
}

bluetooth_media_playing() {
    local active_ports
    active_ports=$(dumpsys audio 2>/dev/null |
        sed -n '/AudioPlaybackConfiguration .*state:started .*usage=USAGE_MEDIA/s/.* deviceId:\([1-9][0-9]*\) .*/\1/p')
    [ -n "$active_ports" ] || return 1
    dumpsys media.audio_policy 2>/dev/null |
        awk -v ports="$active_ports" '
            BEGIN { n = split(ports, ids) }
            /Port ID: .*AUDIO_DEVICE_OUT_BLUETOOTH_A2DP/ {
                for (i = 1; i <= n; i++)
                    if (index($0, "Port ID: " ids[i] ";")) playing = 1
            }
            END { exit !playing }
        '

}

check_and_roam_once() {
    # So verifica com a tela ligada (consumo zero em Deep Sleep)
    if ! dumpsys power 2>/dev/null | grep -q "mWakefulness=Awake"; then
        return 0
    fi

    if [ -r "$TUNE_CONFIG" ]; then
        local roam= gain= first= second= line key val tab
        tab=$(printf '\t')
        while IFS= read -r line; do
            key=${line%%"$tab"*}
            val=${line#*"$tab"}
            case "$key" in
                wifi_roam) roam=$val ;;
                wifi_first) first=$val ;;
                wifi_second) second=$val ;;
                wifi_gain) gain=$val ;;
            esac
        done < "$TUNE_CONFIG"
        [ "$roam" != 0 ] || return 0
        SSID_1=$first
        SSID_2=$second
        MIN_GAIN=$gain
        case "$MIN_GAIN" in ''|*[!0-9]*) return 0 ;; esac
        [ -n "$SSID_1" ] && [ -n "$SSID_2" ] && [ "$SSID_1" != "$SSID_2" ] || return 0
        EMERGENCY_GAIN=$((MIN_GAIN > 5 ? MIN_GAIN - 2 : 3))
    fi
    wifi_status=$(cmd wifi status 2>/dev/null)
    curr_ssid=""
    if printf '%s\n' "$wifi_status" | grep -Fxq "Wifi is connected to \"$SSID_1\""; then
        curr_ssid="$SSID_1"
        other_ssid="$SSID_2"
    elif printf '%s\n' "$wifi_status" | grep -Fxq "Wifi is connected to \"$SSID_2\""; then
        curr_ssid="$SSID_2"
        other_ssid="$SSID_1"
    else
        return 0
    fi

    curr_rssi=$(echo "$wifi_status" | sed -n 's/.*RSSI: \(-[0-9]*\).*/\1/p' | head -n1)
    [ -z "$curr_rssi" ] && return 0
    link_mbps=$(echo "$wifi_status" | sed -n 's/.*Link speed: \([0-9]*\)Mbps.*/\1/p' | head -n1)

    # Sinal critico troca imediatamente. O sinal moderado requer duas leituras.
    is_weak=0
    is_emergency=0
    if [ "$curr_rssi" -le "$EMERGENCY_RSSI" ]; then
        is_weak=1
        is_emergency=1
    elif [ "$curr_rssi" -lt "$WEAK_RSSI" ]; then
        is_weak=1
    elif [ "$curr_rssi" -lt "$SLOW_RSSI" ] && [ -n "$link_mbps" ] && [ "$link_mbps" -le "$SLOW_LINK_MBPS" ]; then
        is_weak=1
    fi

    if [ "$is_weak" -eq 0 ]; then
        echo "0" > "$STREAK_FILE" 2>/dev/null
        return 0
    fi

    if [ "$is_emergency" -eq 0 ]; then
        prev_streak=$(cat "$STREAK_FILE" 2>/dev/null || echo 0)
        case "$prev_streak" in ''|*[!0-9]*) prev_streak=0 ;; esac
        curr_streak=$((prev_streak + 1))
        echo "$curr_streak" > "$STREAK_FILE" 2>/dev/null
        [ "$curr_streak" -lt "$STREAK_REQUIRED" ] && return 0
    fi

    req_gain="$MIN_GAIN"
    [ "$is_emergency" -eq 1 ] && req_gain="$EMERGENCY_GAIN"

    if [ "$is_emergency" -eq 0 ] && bluetooth_media_playing; then
        # Durante audio Bluetooth, aproveita somente resultados recentes do Android.
        scan_out=$(cmd wifi list-scan-results 2>/dev/null)
        other_rssi=$(get_best_rssi "$other_ssid" "$scan_out" 8)
    else
        cmd wifi start-scan >/dev/null 2>&1
        [ "$SCAN_WAIT" -gt 0 ] && sleep "$SCAN_WAIT"
        scan_out=$(cmd wifi list-scan-results 2>/dev/null)
        other_rssi=$(get_best_rssi "$other_ssid" "$scan_out" 30)
    fi
    [ -z "$other_rssi" ] && return 0

    diff=$((other_rssi - curr_rssi))
    if [ "$diff" -ge "$req_gain" ]; then
        if connect_saved_ssid "$other_ssid"; then
            echo "0" > "$STREAK_FILE" 2>/dev/null
            log_wifi "Sinal fraco em $curr_ssid (${curr_rssi} dBm). Troca executada para $other_ssid (${other_rssi} dBm)."
            [ "$COOLDOWN_WAIT" -gt 0 ] && sleep "$COOLDOWN_WAIT"
        else
            log_wifi "Sinal fraco em $curr_ssid (${curr_rssi} dBm), troca para $other_ssid nao confirmada."
        fi
    fi
}

# O controlador restaura a seleção padrão do Android quando o sentinela é desativado.
if [ ! -r "$TUNE_CONFIG" ] || ! grep -Fxq "$(printf 'wifi_roam\t0')" "$TUNE_CONFIG"; then
    cmd wifi set-network-selection-config disabled disabled -a 1 >/dev/null 2>&1 || true
fi

if [ "${WIFI_ROAM_ONCE:-0}" = "1" ]; then
    check_and_roam_once
    exit 0
fi

while true; do
    if dumpsys power 2>/dev/null | grep -q "mWakefulness=Awake"; then
        check_and_roam_once
        sleep "$CHECK_INTERVAL"
    else
        sleep "$SLEEP_INTERVAL"
    fi
done
