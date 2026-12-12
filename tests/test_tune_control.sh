#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
test_root=$(mktemp -d)
trap 'rm -rf "$test_root"' EXIT
export TUNE_STATE_DIR="$test_root/state" TUNE_SYS_ROOT="$test_root"
mkdir -p "$test_root/sys/class/power_supply/battery"
printf '%s\n' 100 > "$test_root/sys/class/power_supply/battery/batt_full_capacity"
command=(sh ./tune_control.sh)
test "$("${command[@]}" get side_ms)" = 230
if printf 'charge_limit\t101\n' | "${command[@]}" apply; then exit 5; fi
test "$(cat "$test_root/sys/class/power_supply/battery/batt_full_capacity")" = 100
printf 'charge_limit\t85\nwifi_first\tMinha Rede\nwifi_gain\t18\n' | "${command[@]}" apply
test "$(cat "$test_root/sys/class/power_supply/battery/batt_full_capacity")" = 85
test "$("${command[@]}" get wifi_first)" = 'Minha Rede'
test "$("${command[@]}" get wifi_gain)" = 18
if printf 'wifi_gain\t29\nfoo\tx\n' | "${command[@]}" apply; then exit 6; fi
test "$("${command[@]}" get wifi_gain)" = 18
mkdir -p "$test_root/bin"
export PATH="$test_root/bin:$PATH"
export MOCK_FIREWALL="$test_root"
cat > "$test_root/bin/pm" <<'MOCK'
#!/bin/sh
echo 'package:com.jamworks.dynamicspot uid:10346'
MOCK
cat > "$test_root/bin/iptables" <<'MOCK'
#!/bin/sh
for f in "$@"; do
    case "$f" in -C|-D|-I) command=$f ;; esac
done
case "$*" in
    *" --comment s20fe-stock-tune "*) kind=managed ;;
    *" -m owner --uid-owner 10346 -j DROP") kind=legacy ;;
    *) exit 6 ;;
esac
file=$MOCK_FIREWALL/${0##*/}.$kind
case "$command" in
    -C) test -f "$file" ;;
    -D) rm "$file" ;;
    -I) touch "$file" ;;
    *) exit 7 ;;
esac
MOCK
chmod +x "$test_root/bin/pm" "$test_root/bin/iptables"
ln -s iptables "$test_root/bin/ip6tables"
touch "$test_root/iptables.legacy" "$test_root/ip6tables.legacy" "$test_root/firewall.other"
printf 'dynamicspot_block\t0\n' | "${command[@]}" apply
test ! -e "$test_root/iptables.legacy"
test ! -e "$test_root/ip6tables.legacy"
test -e "$test_root/firewall.other"
printf 'dynamicspot_block\t1\n' | "${command[@]}" apply
test -e "$test_root/iptables.managed"
test -e "$test_root/ip6tables.managed"
echo 'ALL TUNE CONTROL TESTS PASSED'
