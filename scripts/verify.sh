#!/bin/bash
# Post-reboot verification.
set -uo pipefail

: "${DEVICE_HOST:?Set DEVICE_HOST, e.g. user@192.168.1.10}"
: "${SSH_PASSWORD:?Set SSH_PASSWORD}"

ASK="$(cd "$(dirname "$0")" && pwd)/ssh_askpass.sh"
EXPECT_MD5="${EXPECT_MD5:-8a17387ceae8a5636c5577c0c63ed855}"

run_ssh() {
  SSH_ASKPASS="$ASK" SSH_ASKPASS_REQUIRE=force \
  SSH_PASSWORD="$SSH_PASSWORD" DISPLAY="${DISPLAY:-:0}" \
    ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o ConnectTimeout=10 "$DEVICE_HOST" "$@"
}

echo "===== Kernel ====="
run_ssh "uname -a; echo; md5sum /boot/Image"

echo "===== Charger log ====="
run_ssh "dmesg | grep -iE 'AC fallback|USB fallback|charger detect|rk817-charger' | tail -20"

echo "===== Battery ====="
run_ssh "for f in /sys/class/power_supply/*/current_now /sys/class/power_supply/*/voltage_now /sys/class/power_supply/*/status; do [ -r \"\$f\" ] && echo \"\$f = \$(cat \"\$f\")\"; done"

echo "===== WiFi ====="
run_ssh "lsmod | grep -i 8723ds || echo '8723ds NOT LOADED'; ip link show wlan0 2>/dev/null || echo 'wlan0 MISSING'"

echo "===== Errors ====="
run_ssh "dmesg | grep -iE 'version magic|Unknown symbol|probe.*fail|8723ds.*error' | tail -30 || true"

echo "===== Result ====="
md5=$(run_ssh "md5sum /boot/Image" | awk '{print $1}')
if [ "$md5" = "$EXPECT_MD5" ]; then
  echo "Image md5 OK: $md5"
else
  echo "WARNING: Image md5=$md5 expected=$EXPECT_MD5"
fi
