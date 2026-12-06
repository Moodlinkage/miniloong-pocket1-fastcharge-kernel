#!/bin/bash
# 安全地把重新编译的 Image 部署到掌机。
# Safely deploy a rebuilt Image to the handheld.
set -euo pipefail

: "${DEVICE_HOST:?请设置 DEVICE_HOST，例如 user@192.168.1.10 / Set DEVICE_HOST, e.g. user@192.168.1.10}"
: "${SSH_PASSWORD:?请设置 SSH_PASSWORD / Set SSH_PASSWORD}"

IMAGE="${1:-./arch/arm64/boot/Image}"
ASK="$(cd "$(dirname "$0")" && pwd)/ssh_askpass.sh"
ORIG_MD5="${ORIG_MD5:-b8f195da2cf2d9681b1126def4a7f41a}"
REMOTE_USER="${DEVICE_HOST%%@*}"
REMOTE_TMP="${REMOTE_TMP_DIR:-/home/$REMOTE_USER}"

if [ ! -f "$IMAGE" ]; then
  echo "未找到 Image / Image not found: $IMAGE" >&2
  exit 1
fi

NEW_MD5=$(md5sum "$IMAGE" | awk '{print $1}')

run_ssh() {
  SSH_ASKPASS="$ASK" SSH_ASKPASS_REQUIRE=force \
  SSH_PASSWORD="$SSH_PASSWORD" DISPLAY="${DISPLAY:-:0}" \
    ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o ConnectTimeout=10 "$DEVICE_HOST" "$@"
}

run_scp() {
  SSH_ASKPASS="$ASK" SSH_ASKPASS_REQUIRE=force \
  SSH_PASSWORD="$SSH_PASSWORD" DISPLAY="${DISPLAY:-:0}" \
    scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o ConnectTimeout=10 "$@"
}

echo "== 1/5 检查当前内核 / Check current kernel =="
run_ssh "echo '--- current:'; md5sum /boot/Image; echo '--- backup:'; md5sum /boot/kernel-backup/Image.orig"

cur=$(run_ssh "md5sum /boot/Image" | awk '{print $1}')
if [ "$cur" != "$ORIG_MD5" ] && [ "${ALLOW_REDEPLOY:-0}" != "1" ]; then
  echo "拒绝部署：/boot/Image 不是已知的原厂镜像（$cur）。" >&2
  echo "Refusing to deploy: /boot/Image is not the known factory image ($cur)." >&2
  echo "只有在你清楚后果时才设置 ALLOW_REDEPLOY=1。/ Set ALLOW_REDEPLOY=1 only if you know what you are doing." >&2
  exit 1
fi

echo "== 2/5 上传 Image / Upload Image =="
run_scp "$IMAGE" "$DEVICE_HOST:$REMOTE_TMP/Image.fixed"
up=$(run_ssh "md5sum $REMOTE_TMP/Image.fixed" | awk '{print $1}')
if [ "$up" != "$NEW_MD5" ]; then
  echo "上传校验不一致 / Upload checksum mismatch: $up != $NEW_MD5" >&2
  exit 1
fi

echo "== 3/5 替换 /boot/Image / Replace /boot/Image =="
run_ssh "printf '%s\n' '$SSH_PASSWORD' | sudo -S cp $REMOTE_TMP/Image.fixed /boot/Image && printf '%s\n' '$SSH_PASSWORD' | sudo -S sync"

echo "== 4/5 验证 / Verify =="
final=$(run_ssh "md5sum /boot/Image" | awk '{print $1}')
if [ "$final" != "$NEW_MD5" ]; then
  echo "部署校验失败，正在恢复原厂镜像…… / Deployed checksum mismatch. Restoring factory image..." >&2
  run_ssh "printf '%s\n' '$SSH_PASSWORD' | sudo -S cp /boot/kernel-backup/Image.orig /boot/Image && printf '%s\n' '$SSH_PASSWORD' | sudo -S sync" || true
  exit 1
fi

echo "== 5/5 完成（未重启）/ Done (not rebooted) =="
echo "部署成功 / DEPLOY_OK md5=$final"
echo "请手动重启，然后运行 scripts/verify.sh。/ Reboot manually, then run scripts/verify.sh"
