#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
cat > "$temp/am" <<'SH'
#!/bin/sh
printf '%s\n' "$*"
SH
chmod +x "$temp/am"
result=$(PATH="$temp:$PATH" sh "$root/action.sh")
test "$result" = "start --user current -n com.antigravity.supereco/.MainActivity"
