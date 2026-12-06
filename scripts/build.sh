#!/bin/bash
# Build the patched dArkOS 5.10.226 kernel for MINILOONG Pocket 1.
set -euo pipefail

ROOT="${1:-$(pwd)}"
SRC="${KERNEL_SRC:-$ROOT/kernel_src_lf}"
TC="${CROSS_COMPILE_BIN:-$ROOT/toolchain/arm-gnu-toolchain-13.2.Rel1-mingw-w64-i686-aarch64-none-linux-gnu/bin}"
JOBS="${JOBS:-8}"

if [ ! -d "$SRC" ]; then
  echo "Kernel source not found: $SRC" >&2
  echo "Set KERNEL_SRC or pass the workspace root as argument." >&2
  exit 1
fi

echo "Source: $SRC"
echo "Toolchain: $TC"
echo "Jobs: $JOBS"

cd "$SRC"

for p in "$ROOT"/patches/*.patch; do
  [ -f "$p" ] || continue
  echo "Applying $(basename "$p")"
  patch -p1 --forward < "$p" || true
done

if [ -f scripts/gcc-wrapper.py ]; then
  echo "Disabling dArkOS gcc-wrapper.py"
  mv scripts/gcc-wrapper.py scripts/gcc-wrapper.py.disabled
fi

cp "$ROOT/configs/build.config" .config

export ARCH=arm64
export CROSS_COMPILE="$TC/aarch64-none-linux-gnu-"

echo "Pre-generating asn1 files"
make ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
  crypto/rsapubkey.asn1.c crypto/rsapubkey.asn1.h \
  crypto/rsaprivkey.asn1.c crypto/rsaprivkey.asn1.h \
  crypto/sm2signature.asn1.c crypto/sm2signature.asn1.h \
  crypto/ecrdsa_params.asn1.c crypto/ecrdsa_params.asn1.h \
  crypto/ecrdsa_pub_key.asn1.c crypto/ecrdsa_pub_key.asn1.h

echo "Building Image"
make KCFLAGS="-Wno-error" -j"$JOBS" Image

echo "BUILD_OK: $SRC/arch/arm64/boot/Image"
md5sum "$SRC/arch/arm64/boot/Image"
