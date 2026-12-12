#!/bin/bash
set -e

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SUPER_ECO="${REPO_DIR}/super_eco.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

# Setup mock sysfs / procfs / dev / bin
export SYS_ROOT="$TMP_ROOT/sysroot"
export MODDIR="$TMP_ROOT/mod"
export WP_BAK_DIR="$TMP_ROOT/wp_bak"
export PATH="$TMP_ROOT/bin:$PATH"

mkdir -p "$MODDIR" "$TMP_ROOT/bin" \
    "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0/schedutil" \
    "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/schedutil" \
    "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/schedutil" \
    "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/devfreq" \
    "$SYS_ROOT/sys/class/input_booster/touch" \
    "$SYS_ROOT/dev/stune/top-app" \
    "$SYS_ROOT/dev/cpuset/foreground" \
    "$SYS_ROOT/dev/cpuset/background" \
    "$SYS_ROOT/proc/sys/vm" \
    "$SYS_ROOT/proc/sys/kernel" \
    "$SYS_ROOT/data/system/users/0/wallpaper_lock_images"

printf '%600s' 'H' > "$SYS_ROOT/data/system/users/0/wallpaper"
printf '%600s' 'L' > "$SYS_ROOT/data/system/users/0/wallpaper_lock_images/wallpaper_lock"

for i in 0 1 2 3 4 5 6 7; do
    mkdir -p "$SYS_ROOT/sys/devices/system/cpu/cpu$i/cpufreq/schedutil"
    echo "500" > "$SYS_ROOT/sys/devices/system/cpu/cpu$i/cpufreq/schedutil/up_rate_limit_us"
    echo "10000" > "$SYS_ROOT/sys/devices/system/cpu/cpu$i/cpufreq/schedutil/down_rate_limit_us"
done

echo "1804800" > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq"
echo "2419200" > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq"
echo "2841600" > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq"
echo "1478400" > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/schedutil/rtg_boost_freq"
echo "1555200" > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/schedutil/rtg_boost_freq"

echo "587000000" > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/max_gpuclk"
echo "80" > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/idle_timer"
echo "0" > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_bus_on"
echo "0" > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_rail_on"
echo "0" > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_clk_on"

echo "200 1804800 1017 2 5" > "$SYS_ROOT/sys/class/input_booster/touch/head"
echo "500 1459200 1017 2 5" > "$SYS_ROOT/sys/class/input_booster/touch/tail"

echo "10" > "$SYS_ROOT/dev/stune/top-app/schedtune.boost"
echo "0-6" > "$SYS_ROOT/dev/cpuset/foreground/cpus"
echo "0-3" > "$SYS_ROOT/dev/cpuset/background/cpus"
echo "1000" > "$SYS_ROOT/proc/sys/vm/dirty_writeback_centisecs"
echo "1" > "$SYS_ROOT/proc/sys/kernel/sched_schedstats"

# Mock Android settings & resetprop
SETTINGS_DB="$TMP_ROOT/settings.db"
cat << 'EOF' > "$SETTINGS_DB"
system:min_refresh_rate=48.0
system:peak_refresh_rate=120.0
secure:refresh_rate_mode=2
secure:aod_mode=1
global:mobile_data_always_on=1
global:wifi_scan_always_enabled=1
global:ble_scan_always_enabled=1
global:cached_apps_freezer=default
EOF

cat << EOF > "$TMP_ROOT/bin/settings"
#!/bin/bash
DB="$SETTINGS_DB"
cmd="\$1"; ns="\$2"; key="\$3"; val="\$4"
if [ "\$cmd" = "get" ]; then
    val_out=\$(grep "^\${ns}:\${key}=" "\$DB" | cut -d= -f2-)
    [ -n "\$val_out" ] && echo "\$val_out" || echo "null"
elif [ "\$cmd" = "put" ]; then
    grep -v "^\${ns}:\${key}=" "\$DB" > "\$DB.tmp" && mv "\$DB.tmp" "\$DB"
    echo "\${ns}:\${key}=\${val}" >> "\$DB"
elif [ "\$cmd" = "delete" ]; then
    grep -v "^\${ns}:\${key}=" "\$DB" > "\$DB.tmp" && mv "\$DB.tmp" "\$DB"
fi
EOF
chmod +x "$TMP_ROOT/bin/settings"

PROPS_DB="$TMP_ROOT/props.db"
touch "$PROPS_DB"
cat << EOF > "$TMP_ROOT/bin/resetprop"
#!/bin/bash
DB="$PROPS_DB"
if [ "\$#" -eq 1 ]; then
    grep "^\$1=" "\$DB" | cut -d= -f2-
elif [ "\$#" -eq 2 ]; then
    grep -v "^\$1=" "\$DB" > "\$DB.tmp" && mv "\$DB.tmp" "\$DB"
    echo "\$1=\$2" >> "\$DB"
fi
EOF
chmod +x "$TMP_ROOT/bin/resetprop"

WP_DIM_FILE="$TMP_ROOT/wp_dim"
echo "0.0" > "$WP_DIM_FILE"
cat << EOF > "$TMP_ROOT/bin/cmd"
#!/bin/bash
if [ "\$1" = "package" ]; then
    echo 'package:com.antigravity.supereco uid:10424'
elif [ "\$1" = "wallpaper" ] && [ "\$2" = "dim-with-uid" ] && [ "\$3" = "10424" ]; then
    echo "\$4" > "$WP_DIM_FILE"
fi
EOF
chmod +x "$TMP_ROOT/bin/cmd"

assert_eq() {
    local actual="$1"
    local expected="$2"
    local msg="$3"
    if [ "$actual" != "$expected" ]; then
        echo "FAIL: $msg (expected '$expected', got '$actual')"
        exit 1
    fi
}

# Test 1: status inicial = 0
assert_eq "$(sh "$SUPER_ECO" status)" "0" "Initial status should be 0"

# Test 2: ativar Super Eco
sh "$SUPER_ECO" on
assert_eq "$(sh "$SUPER_ECO" status)" "1" "Status after 'on' should be 1"
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq")" "1382400" "Prime CPU capped"
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq")" "1478400" "Big CPU capped"
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq")" "1516800" "Little CPU capped"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/max_gpuclk")" "400000000" "GPU max capped"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_bus_on")" "0" "GPU force_bus_on disabled"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/idle_timer")" "50" "GPU idle_timer lowered"
assert_eq "$(settings get system peak_refresh_rate)" "60.0" "Refresh rate locked to 60Hz"
assert_eq "$(settings get secure aod_mode)" "0" "AOD disabled"
assert_eq "$(settings get global mobile_data_always_on)" "1" "mobile_data_always_on untouched"
assert_eq "$(settings get global wifi_scan_always_enabled)" "1" "wifi_scan_always_enabled untouched"
assert_eq "$(settings get global ble_scan_always_enabled)" "1" "ble_scan_always_enabled untouched"
assert_eq "$(settings get global cached_apps_freezer)" "default" "Eco preserves the system freezer settings"
assert_eq "$(cat "$SYS_ROOT/proc/sys/vm/dirty_writeback_centisecs")" "1500" "dirty_writeback_centisecs increased"
assert_eq "$(cat "$WP_DIM_FILE")" "0.85" "Home and lock wallpaper get dimmed"
assert_eq "$(wc -c < "$SYS_ROOT/data/system/users/0/wallpaper")" "600" "Home wallpaper stays registered"
assert_eq "$(wc -c < "$SYS_ROOT/data/system/users/0/wallpaper_lock_images/wallpaper_lock")" "600" "Lock wallpaper stays registered"
test ! -e "$WP_BAK_DIR"


# Test 3: desativar Super Eco e restaurar exatamente valores anteriores
sh "$SUPER_ECO" off
assert_eq "$(sh "$SUPER_ECO" status)" "0" "Status after 'off' should be 0"
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq")" "2841600" "Prime CPU restored"
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq")" "2419200" "Big CPU restored"
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq")" "1804800" "Little CPU restored"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/max_gpuclk")" "587000000" "GPU max restored"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_bus_on")" "0" "GPU force_bus_on stays released at idle"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/idle_timer")" "80" "GPU idle_timer restored"
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpu4/cpufreq/schedutil/up_rate_limit_us")" "500" "Schedutil up_rate_limit_us restored to 500"
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/schedutil/rtg_boost_freq")" "1478400" "RTG boost p4 restored to 1478400"
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/schedutil/rtg_boost_freq")" "1555200" "RTG boost p7 restored to 1555200"
assert_eq "$(settings get system peak_refresh_rate)" "120.0" "Refresh rate restored to 120Hz"
assert_eq "$(settings get secure aod_mode)" "1" "AOD restored"
assert_eq "$(settings get global mobile_data_always_on)" "1" "mobile_data_always_on restored"
assert_eq "$(cat "$SYS_ROOT/proc/sys/vm/dirty_writeback_centisecs")" "1000" "dirty_writeback_centisecs restored"

assert_eq "$(cat "$WP_DIM_FILE")" "0" "The dim request is released on exit"

# Test 4: toggle 0 -> 1 -> 0
sh "$SUPER_ECO" toggle
assert_eq "$(sh "$SUPER_ECO" status)" "1" "Toggle 0 -> 1"
sh "$SUPER_ECO" toggle
assert_eq "$(sh "$SUPER_ECO" status)" "0" "Toggle 1 -> 0"

echo "ALL TESTS PASSED!"
