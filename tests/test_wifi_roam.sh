#!/bin/bash
set -e

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WIFI_ROAM="${REPO_DIR}/wifi_roam.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

export MODDIR="$TMP_ROOT/mod"
export WIFI_CONFIG_STORE="$TMP_ROOT/WifiConfigStore.xml"
export WIFI_ROAM_ONCE=1
export CHECK_INTERVAL=0
export SCAN_WAIT=0
export VERIFY_WAIT=0
export TUNE_STATE_DIR="$TMP_ROOT/tune"
export COOLDOWN_WAIT=0
export STREAK_FILE="$TMP_ROOT/wifi_roam.streak"
export PATH="$TMP_ROOT/bin:$PATH"

mkdir -p "$MODDIR" "$TMP_ROOT/bin"
mkdir -p "$TUNE_STATE_DIR"
printf "wifi_roam\t1\nwifi_first\tFixtureSala\nwifi_second\tFixtureQuarto\nwifi_gain\t12\n" > "$TUNE_STATE_DIR/config.tsv"

cat << 'EOF' > "$WIFI_CONFIG_STORE"
<WifiConfiguration>
<string name="ConfigKey">&quot;FixtureSala-turbo&quot;WPA_PSK</string>
<string name="SSID">&quot;FixtureSala-turbo&quot;</string>
<string name="PreSharedKey">&quot;wrongpass&quot;</string>
</WifiConfiguration>
<WifiConfiguration>
<string name="ConfigKey">&quot;FixtureSala&quot;WPA_PSK</string>
<string name="SSID">&quot;FixtureSala&quot;</string>
<string name="PreSharedKey">&quot;sala&amp;pass&quot;</string>
</WifiConfiguration>
<WifiConfiguration>
<string name="ConfigKey">&quot;FixtureQuarto&quot;SAE</string>
<string name="SSID">&quot;FixtureQuarto&quot;</string>
<string name="PreSharedKey">&quot;quarto123&quot;</string>
</WifiConfiguration>
EOF

STATE_WAKE="Awake"
STATE_SSID="FixtureQuarto"
STATE_RSSI="-50"
SCAN_RESULTS=""
CONNECT_LOG="$TMP_ROOT/connect.log"
SCAN_LOG="$TMP_ROOT/scan.log"

cat << EOF > "$TMP_ROOT/bin/dumpsys"
#!/bin/bash
echo "mWakefulness=\$(cat "$TMP_ROOT/wake")"
EOF
chmod +x "$TMP_ROOT/bin/dumpsys"

cat << EOF > "$TMP_ROOT/bin/cmd"
#!/bin/bash
if [ "\$1" = "wifi" ]; then
    case "\$2" in
        status)
            echo "Wifi is connected to \"\$(cat "$TMP_ROOT/ssid")\""
            echo "WifiInfo: RSSI: \$(cat "$TMP_ROOT/rssi"), Link speed: 100Mbps, Supplicant state: COMPLETED"
            ;;
        start-scan)
            echo "scan" >> "$SCAN_LOG"
            ;;
        list-scan-results)
            cat "$TMP_ROOT/scan"
            ;;
        connect-network)
            shift 2
            echo "\$*" >> "$CONNECT_LOG"
            echo "\$1" > "$TMP_ROOT/ssid"
            ;;
    esac
fi
EOF
chmod +x "$TMP_ROOT/bin/cmd"

run_once() {
    : > "$CONNECT_LOG"
    : > "$SCAN_LOG"
    sh "$WIFI_ROAM"
}

assert_eq() {
    local actual="$1"
    local expected="$2"
    local msg="$3"
    if [ "$actual" != "$expected" ]; then
        echo "FAIL: $msg (expected '$expected', got '$actual')"
        exit 1
    fi
}

# Case 1: Screen asleep -> no scan, no connect
echo "Asleep" > "$TMP_ROOT/wake"
echo "FixtureQuarto" > "$TMP_ROOT/ssid"
echo "-85" > "$TMP_ROOT/rssi"
echo "  aa:bb:cc:dd:ee:ff       2422    -30(0:-30/1:-30)     1.0    FixtureSala                     [WPA2]" > "$TMP_ROOT/scan"
run_once
assert_eq "$(wc -l < "$SCAN_LOG" | tr -d ' ')" "0" "Screen asleep should not scan"

# Case 2: Strong signal (-50 dBm) -> no scan, no connect
echo "Awake" > "$TMP_ROOT/wake"
echo "-50" > "$TMP_ROOT/rssi"
run_once
assert_eq "$(wc -l < "$SCAN_LOG" | tr -d ' ')" "0" "Strong signal should not scan"

# Case 3: Single transient weak dip (-66 dBm) -> debounced, no switch yet; 2nd dip scans, insufficient gain (<14 dBm) -> no switch
echo "-66" > "$TMP_ROOT/rssi"
echo "  aa:bb:cc:dd:ee:ff       2422    -56(0:-56/1:-56)     1.0    FixtureSala                     [WPA2]" > "$TMP_ROOT/scan"
run_once
assert_eq "$(wc -l < "$SCAN_LOG" | tr -d ' ')" "0" "First mild weak reading should be debounced (no scan yet)"
run_once
assert_eq "$(wc -l < "$SCAN_LOG" | tr -d ' ')" "1" "Second consecutive weak reading should scan"
assert_eq "$(wc -l < "$CONNECT_LOG" | tr -d ' ')" "0" "Insufficient gain (<14 dBm) should not switch"

# Recovery resets streak: strong signal (-50) resets streak so one dip later won't trigger
echo "-50" > "$TMP_ROOT/rssi"
run_once
echo "-68" > "$TMP_ROOT/rssi"
run_once
assert_eq "$(wc -l < "$SCAN_LOG" | tr -d ' ')" "0" "Strong reading must reset consecutive weak streak"

# Case 4: Slow 2.4GHz link (-62 dBm at 17Mbps), confirmed on 2nd check, other network -37 dBm -> switches
cat << EOF > "$TMP_ROOT/bin/cmd"
#!/bin/bash
if [ "\$1" = "wifi" ]; then
    case "\$2" in
        status)
            echo "Wifi is connected to \"\$(cat "$TMP_ROOT/ssid")\""
            echo "WifiInfo: RSSI: \$(cat "$TMP_ROOT/rssi"), Link speed: \$(cat "$TMP_ROOT/mbps" 2>/dev/null || echo 100)Mbps, Supplicant state: COMPLETED"
            ;;
        start-scan)
            echo "scan" >> "$SCAN_LOG"
            ;;
        list-scan-results)
            cat "$TMP_ROOT/scan"
            ;;
        connect-network)
            shift 2
            echo "\$*" >> "$CONNECT_LOG"
            echo "\$1" > "$TMP_ROOT/ssid"
            ;;
    esac
fi
EOF
chmod +x "$TMP_ROOT/bin/cmd"
: > "$STREAK_FILE"
echo "FixtureSala" > "$TMP_ROOT/ssid"
echo "-62" > "$TMP_ROOT/rssi"
echo "17" > "$TMP_ROOT/mbps"
echo "  ec:b9:31:fc:71:b5       5240    -37(0:-37/1:-37)     1.0    FixtureQuarto                      [WPA3]" > "$TMP_ROOT/scan"
run_once
assert_eq "$(wc -l < "$CONNECT_LOG" | tr -d ' ')" "0" "First slow reading confirms stability before roaming"
run_once
assert_eq "$(cat "$CONNECT_LOG")" "FixtureQuarto wpa3 quarto123" "Second consecutive slow 2.4GHz link (-62dBm/17Mbps) should switch to strong FixtureQuarto"
echo "100" > "$TMP_ROOT/mbps"
echo "FixtureQuarto" > "$TMP_ROOT/ssid"

# Case 5: Emergency weak signal (-78 dBm <= -74) switches IMMEDIATELY on 1st sample, ignoring FixtureSala-turbo
: > "$STREAK_FILE"
echo "-78" > "$TMP_ROOT/rssi"
cat << 'EOF' > "$TMP_ROOT/scan"
  11:22:33:44:55:66       5240    -20(0:-20/1:-20)     1.0    FixtureSala-turbo               [WPA2]
  aa:bb:cc:dd:ee:ff       2422    -42(0:-42/1:-42)     1.0    FixtureSala                     [WPA2]
EOF
run_once
assert_eq "$(cat "$CONNECT_LOG")" "FixtureSala wpa2 sala&pass" "Emergency RSSI (-78 dBm) should switch immediately to FixtureSala (ignoring -turbo)"

# Case 5: Stale scan result (>1000.0 or >30s old) must be ignored
echo "-78" > "$TMP_ROOT/rssi"
cat << 'EOF' > "$TMP_ROOT/scan"
  aa:bb:cc:dd:ee:ff       2422    -30(0:-30/1:-30)   >1000.0    FixtureSala                     [WPA2]
  aa:bb:cc:dd:ee:00       5240    -35(0:-35/1:-35)    45.0     FixtureSala                     [WPA2]
EOF
run_once
assert_eq "$(wc -l < "$CONNECT_LOG" | tr -d ' ')" "0" "Stale scan results (>30s or >1000.0) should be ignored"

# Case 6: Reverse direction -> FixtureSala weak (-80 dBm), FixtureQuarto strong (-38 dBm, SAE/wpa3)
echo "FixtureSala" > "$TMP_ROOT/ssid"
echo "-80" > "$TMP_ROOT/rssi"
echo "  ec:b9:31:fc:71:b5       5240    -38(0:-38/1:-38)     1.0    FixtureQuarto                      [WPA3]" > "$TMP_ROOT/scan"
run_once
assert_eq "$(cat "$CONNECT_LOG")" "FixtureQuarto wpa3 quarto123" "Should switch back to FixtureQuarto with wpa3"

# Case 7: Active BT A2DP stream skips mild (-67 dBm) Wi-Fi scan to prevent 2.4GHz audio stutter, but still allows emergency (-78 dBm)
cat << EOF > "$TMP_ROOT/bin/dumpsys"
#!/bin/bash
if [ "\$1" = "power" ]; then
    echo "mWakefulness=\$(cat "$TMP_ROOT/wake")"
elif [ "\$1" = "audio" ]; then
    echo "AudioPlaybackConfiguration player=1 deviceId:47 state:started usage=USAGE_MEDIA"
elif [ "\$1" = "media.audio_policy" ]; then
    echo "Port ID: 47; AUDIO_DEVICE_OUT_BLUETOOTH_A2DP"
fi
EOF
chmod +x "$TMP_ROOT/bin/dumpsys"
: > "$STREAK_FILE"
echo "FixtureQuarto" > "$TMP_ROOT/ssid"
echo "-67" > "$TMP_ROOT/rssi"
echo "  aa:bb:cc:dd:ee:ff       2422    -35(0:-35/1:-35)     1.0    FixtureSala                     [WPA2]" > "$TMP_ROOT/scan"
run_once
run_once
assert_eq "$(wc -l < "$SCAN_LOG" | tr -d ' ')" "0" "Mild weak Wi-Fi should not scan during active BT A2DP playback"

# Case 8: disable the sentry through the same root settings file used by the app.
mkdir -p "$TUNE_STATE_DIR"
printf 'wifi_roam\t0\nwifi_first\tFixtureSala\nwifi_second\tFixtureQuarto\nwifi_gain\t12\n' > "$TUNE_STATE_DIR/config.tsv"
echo "FixtureQuarto" > "$TMP_ROOT/ssid"
echo "-85" > "$TMP_ROOT/rssi"
run_once
assert_eq "$(wc -l < "$SCAN_LOG" | tr -d ' ')" "0" "Disabled sentry must not scan"

echo "ALL WIFI ROAM TESTS PASSED!"
