#!/bin/bash
set -e

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVICE_SH="${REPO_DIR}/service.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

export SYS_ROOT="$TMP_ROOT/sysroot"
export MODDIR="$TMP_ROOT/mod"
export LOGFILE="$MODDIR/optimizer.log"
export PATH="$TMP_ROOT/bin:$PATH"
export SERVICE_LIB_ONLY=1

mkdir -p "$MODDIR" "$TMP_ROOT/bin" \
    "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0" \
    "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4" \
    "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7" \
    "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/devfreq" \
    "$SYS_ROOT/sys/class/input_booster/touch" \
    "$SYS_ROOT/sys/class/devfreq/18590000.qcom,devfreq-l3:qcom,cdsp-cdsp-l3-lat" \
    "$SYS_ROOT/sys/class/devfreq/18590000.qcom,devfreq-l3:qcom,cpu7-cpu-l3-lat" \
    "$SYS_ROOT/sys/class/devfreq/soc:qcom,gpubw" \
    "$SYS_ROOT/sys/class/devfreq/1d84000.ufshc" \
    "$SYS_ROOT/dev/stune/top-app" \
    "$SYS_ROOT/dev/stune/foreground" \
    "$SYS_ROOT/proc/sys/vm"

for c in 0 1 2 3 4 5 6 7; do
    mkdir -p "$SYS_ROOT/sys/devices/system/cpu/cpu$c/cpufreq/schedutil"
done

echo "0" > "$MODDIR/super_eco.state"
echo "40" > "$SYS_ROOT/proc/sys/vm/swappiness"
printf "MemAvailable: 2000000 kB\nCmaFree: 20000 kB\nRbinFree: 250000 kB\n" > "$SYS_ROOT/proc/meminfo"

PM_CALLS="$TMP_ROOT/pm_calls.log"
AM_CALLS="$TMP_ROOT/am_calls.log"
: > "$PM_CALLS"
: > "$AM_CALLS"

cat << EOF > "$TMP_ROOT/bin/pm"
#!/bin/bash
echo "\$*" >> "$PM_CALLS"
EOF
cat << EOF > "$TMP_ROOT/bin/am"
#!/bin/bash
echo "\$*" >> "$AM_CALLS"
EOF
cat << 'EOF' > "$TMP_ROOT/bin/resetprop"
#!/bin/bash
echo "0"
EOF
cat << 'EOF' > "$TMP_ROOT/bin/dumpsys"
#!/bin/bash
echo "mWakefulness=Asleep"
EOF
cat << 'EOF' > "$TMP_ROOT/bin/stop"
#!/bin/bash
exit 0
EOF
cat << 'EOF' > "$TMP_ROOT/bin/iptables"
#!/bin/bash
exit 0
EOF
cat << 'EOF' > "$TMP_ROOT/bin/ip6tables"
#!/bin/bash
exit 0
EOF
chmod +x "$TMP_ROOT/bin/"*

assert_eq() {
    local actual="$1"
    local expected="$2"
    local msg="$3"
    if [ "$actual" != "$expected" ]; then
        echo "FAIL: $msg (expected '$expected', got '$actual')"
        exit 1
    fi
}

# Source functions from service.sh
. "$SERVICE_SH"

# Test 1: rotate_log shrinks oversized log (>204800 bytes)
python3 -c 'print("\n".join(f"line {i}" for i in range(25000)))' > "$LOGFILE"
rotate_log
LINES_AFTER=$(wc -l < "$LOGFILE" | tr -d ' ')
assert_eq "$LINES_AFTER" "200" "rotate_log should trim oversized log to 200 lines"

# Test 2: boost_camera_preview & restore_idle_clocks
boost_camera_preview
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_min_freq")" "2246400" "Camera boost policy4"
assert_eq "$(cat "$SYS_ROOT/dev/stune/foreground/schedtune.boost")" "15" "Camera boost foreground"
assert_eq "$(cat "$SYS_ROOT/sys/class/devfreq/soc:qcom,gpubw/min_freq")" "5931" "Camera boost gpubw"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_bus_on")" "1" "Camera boost GPU bus on"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_rail_on")" "1" "Camera boost GPU rail on"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_clk_on")" "1" "Camera boost GPU clk on"
assert_eq "$(cat "$SYS_ROOT/sys/class/devfreq/1d84000.ufshc/min_freq")" "300000000" "Camera boost UFS controller max"

restore_idle_clocks
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_min_freq")" "710400" "Idle restore policy4"
assert_eq "$(cat "$SYS_ROOT/dev/stune/foreground/schedtune.boost")" "0" "Idle restore foreground"
assert_eq "$(cat "$SYS_ROOT/sys/class/devfreq/soc:qcom,gpubw/min_freq")" "0" "Idle restore gpubw"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_bus_on")" "0" "Idle restore releases GPU bus lock"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_rail_on")" "0" "Idle restore releases GPU rail lock"
assert_eq "$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_clk_on")" "0" "Idle restore releases GPU clk lock"
assert_eq "$(cat "$SYS_ROOT/sys/class/devfreq/1d84000.ufshc/min_freq")" "37500000" "Idle restore UFS controller min"
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpu4/cpufreq/schedutil/down_rate_limit_us")" "10000" "Idle restore schedutil down_rate_limit_us"

# Test 3: periodic_maintenance_step during Asleep does NOT spawn pm calls every 60s
: > "$PM_CALLS"
periodic_maintenance_step 1 1
assert_eq "$(wc -l < "$PM_CALLS" | tr -d ' ')" "0" "Periodic step should not invoke pm every 60s while asleep"

# Test 4: periodic_maintenance_step at hourly cycle (60) runs pm disable + firewall once
: > "$PM_CALLS"
periodic_maintenance_step 60 1
assert_eq "$(grep -c "disable com.samsung.android.game.gos" "$PM_CALLS")" "1" "Hourly cycle should verify gos disabled"

# Test 5: periodic_maintenance_step while Awake refreshes input_booster, schedutil down_rate_limit_us & top-app boost when Super Eco is off
echo "0" > "$MODDIR/super_eco.state"
: > "$SYS_ROOT/sys/class/input_booster/touch/head"
echo "0" > "$SYS_ROOT/sys/devices/system/cpu/cpu4/cpufreq/schedutil/down_rate_limit_us"
echo "1" > "$SYS_ROOT/dev/stune/top-app/schedtune.boost"
periodic_maintenance_step 2 0
assert_eq "$(cat "$SYS_ROOT/sys/class/input_booster/touch/head")" "200 1804800 1017 2 5" "Awake step should restore input_booster"
assert_eq "$(cat "$SYS_ROOT/sys/devices/system/cpu/cpu4/cpufreq/schedutil/down_rate_limit_us")" "10000" "Awake step should restore schedutil down_rate_limit_us after wake reset"
assert_eq "$(cat "$SYS_ROOT/dev/stune/top-app/schedtune.boost")" "10" "Awake step should restore top-app schedtune.boost after wake reset"

# Test 6: detect_screen_asleep treats both Asleep and Dozing as asleep (1), Awake as 0
cat << 'EOF' > "$TMP_ROOT/bin/dumpsys"
#!/bin/bash
echo "mWakefulness=Dozing"
EOF
assert_eq "$(detect_screen_asleep)" "1" "Dozing must be detected as screen asleep"
cat << 'EOF' > "$TMP_ROOT/bin/dumpsys"
#!/bin/bash
echo "mWakefulness=Awake"
EOF
assert_eq "$(detect_screen_asleep)" "0" "Awake must be detected as screen awake"

# Test 7: trim_apps_if_low_mem skips am kill-all when ION/CMA + MemAvailable are healthy, triggers when RbinFree+CmaFree < 120MB or MemAvailable < 700MB
: > "$AM_CALLS"
printf "MemAvailable: 1500000 kB\nCmaFree: 1000 kB\nRbinFree: 250000 kB\n" > "$SYS_ROOT/proc/meminfo"
trim_apps_if_low_mem
assert_eq "$(wc -l < "$AM_CALLS" | tr -d ' ')" "0" "Healthy MemAvailable + RbinFree must not trigger am kill-all"

printf "MemAvailable: 1200000 kB\nCmaFree: 2000 kB\nRbinFree: 40000 kB\n" > "$SYS_ROOT/proc/meminfo"
trim_apps_if_low_mem
assert_eq "$(grep -c "kill-all" "$AM_CALLS")" "1" "Low RbinFree+CmaFree (<120MB) on camera open should trigger am kill-all"

: > "$AM_CALLS"
printf "MemAvailable: 500000 kB\nCmaFree: 50000 kB\nRbinFree: 150000 kB\n" > "$SYS_ROOT/proc/meminfo"
trim_apps_if_low_mem
assert_eq "$(grep -c "kill-all" "$AM_CALLS")" "1" "Critically low MemAvailable (<700MB) should trigger am kill-all"

echo "ALL SERVICE TESTS PASSED!"
