#!/bin/bash
# 为 MINILOONG Pocket 1 编译打过补丁的 dArkOS 5.10.226 内核。
# Build the patched dArkOS 5.10.226 kernel for MINILOONG Pocket 1.
set -euo pipefail

ROOT="${1:-$(pwd)}"
SRC="${KERNEL_SRC:-$ROOT/kernel_src_lf}"
TC="${CROSS_COMPILE_BIN:-$ROOT/toolchain/arm-gnu-toolchain-13.2.Rel1-mingw-w64-i686-aarch64-none-linux-gnu/bin}"
JOBS="${JOBS:-8}"

if [ ! -d "$SRC" ]; then
  echo "未找到内核源码 / Kernel source not found: $SRC" >&2
  echo "请设置 KERNEL_SRC 或把工作区根目录作为参数传入。/ Set KERNEL_SRC or pass the workspace root as argument." >&2
  exit 1
fi

echo "源码目录 / Source: $SRC"
echo "工具链 / Toolchain: $TC"
echo "并行任务 / Jobs: $JOBS"

cd "$SRC"

for p in "$ROOT"/patches/*.patch; do
  [ -f "$p" ] || continue
  echo "应用补丁 / Applying $(basename "$p")"
  patch -p1 --forward < "$p" || true
done

if [ -f scripts/gcc-wrapper.py ]; then
  echo "禁用 dArkOS 的 gcc-wrapper.py / Disabling dArkOS gcc-wrapper.py"
  mv scripts/gcc-wrapper.py scripts/gcc-wrapper.py.disabled
fi

cp "$ROOT/configs/build.config" .config

export ARCH=arm64
export CROSS_COMPILE="$TC/aarch64-none-linux-gnu-"

echo "预生成 asn1 文件 / Pre-generating asn1 files"
make ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
  crypto/rsapubkey.asn1.c crypto/rsapubkey.asn1.h \
  crypto/rsaprivkey.asn1.c crypto/rsaprivkey.asn1.h \
  crypto/sm2signature.asn1.c crypto/sm2signature.asn1.h \
  crypto/ecrdsa_params.asn1.c crypto/ecrdsa_params.asn1.h \
  crypto/ecrdsa_pub_key.asn1.c crypto/ecrdsa_pub_key.asn1.h

echo "正在编译 Image / Building Image"
make KCFLAGS="-Wno-error" -j"$JOBS" Image

echo "编译成功 / BUILD_OK: $SRC/arch/arm64/boot/Image"
md5sum "$SRC/arch/arm64/boot/Image"
