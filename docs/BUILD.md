# 编译指南

## 1. 准备交叉编译环境

测试环境为 Windows + MSYS2，使用 MSYS2 login shell：

```bash
/c/msys64/usr/bin/bash.exe -lc ...
```

安装依赖：

```bash
pacman -S make bc rsync bison flex dtc gcc perl diffutils
```

`perl` 用于生成 `lib/oid_registry_data.c`，`diffutils` 提供 `cmp`，用于 kallsyms 检查。

交叉编译器必须是 **AArch64 Linux** 工具链，不能用 `arm-none-eabi`。测试版本：

```text
Arm GNU Toolchain 13.2.rel1
aarch64-none-linux-gnu-gcc 13.2.1 20231009
```

下载地址：

```text
https://developer.arm.com/downloads/-/arm-gnu-toolchain-downloads
```

选择 `aarch64-none-linux-gnu` 的 Windows 托管版本。

如果下载慢，可使用你自己的代理：

```bash
curl --proxy http://<your-proxy>:<port> ...
git -c http.proxy=http://<your-proxy>:<port> \
    -c https.proxy=http://<your-proxy>:<port> clone ...
```

## 2. 获取源码

```bash
git clone https://github.com/christianhaitian/kernel_5_10_226.git
cd kernel_5_10_226
```

Windows 下直接 checkout 会因保留设备名 `aux.c` 失败，建议用 `git archive` 导出：

```bash
git -c core.autocrlf=false -c core.eol=lf archive HEAD | tar -x -C ../kernel_src_lf
cd ../kernel_src_lf
```

`core.autocrlf=false` 和 `core.eol=lf` 用来避免 CRLF 导致 Kconfig 解析失败。

注意：`tar` 遇到符号链接权限问题可能提前退出并漏掉少量头文件。请对比 `git ls-tree -r --name-only HEAD` 和磁盘文件，补齐缺失文件；其中 `include/dt-bindings/input/linux-event-codes.h` 是符号链接。

## 3. 获取原厂配置

在掌机上运行：

```bash
cat /proc/config.gz | base64
```

或直接用 scp：

```bash
ssh <user>@<device-ip> "cat /proc/config.gz" > factory.config.gz
gzip -dc factory.config.gz > factory.config
```

本仓库的 `configs/factory.config` 是 dArkOS MINILOONG trixie 11182026 的原厂配置，仅作参考。

## 4. 应用补丁

进入源码目录：

```bash
cd kernel_src_lf
```

按顺序应用：

```bash
patch -p1 < ../patches/0001-rk817-ac-fallback.patch
patch -p1 < ../patches/0002-fixdep-crlf.patch
patch -p1 < ../patches/0003-disable-gcc13-abi-options.patch
```

补丁说明：

| 补丁 | 作用 |
|---|---|
| `0001` | 核心快充修复，无 extcon 分类时走 AC fallback |
| `0002` | Windows 托管交叉编译器生成 CRLF `.d` 文件时的 fixdep 兼容 |
| `0003` | 阻止 GCC13 启用 GCC6.3 时代不存在的 ABI 选项 |

另外，dArkOS 自带的 `scripts/gcc-wrapper.py` 会把所有 warning 升级为 error，且是 Python2 风格。请禁用它：

```bash
[ -f scripts/gcc-wrapper.py ] && mv scripts/gcc-wrapper.py scripts/gcc-wrapper.py.disabled
```

## 5. 配置

使用本仓库提供的最终配置：

```bash
cp ../configs/build.config .config
```

**绝对不要运行 `olddefconfig`。**

GCC 13.2 的 `olddefconfig` 会静默开启这些选项：

```text
CONFIG_ARM64_PTR_AUTH
CONFIG_ARM64_MTE
CONFIG_ARM64_TLB_RANGE
CONFIG_STACKPROTECTOR_PER_TASK
CONFIG_DYNAMIC_FTRACE_WITH_REGS
CONFIG_FTRACE_MCOUNT_USE_PATCHABLE_FUNCTION_ENTRY
```

它们会改变内核 ABI / 代码生成，导致开机画面偏移、WiFi 失效。

配置完成后可以只做一次无交互校验：

```bash
make ARCH=arm64 CROSS_COMPILE=<toolchain-bin>/aarch64-none-linux-gnu- syncconfig
```

确认关键项：

```text
CONFIG_FTRACE_MCOUNT_USE_RECORDMCOUNT=y
# CONFIG_LOCALVERSION_AUTO is not set
# CONFIG_MODVERSIONS is not set
```

## 6. 预生成 asn1 文件

`-j` 并行编译时 asn1 文件有生成竞态，建议先手动生成：

```bash
make ARCH=arm64 CROSS_COMPILE=<toolchain-bin>/aarch64-none-linux-gnu- \
  crypto/rsapubkey.asn1.c crypto/rsapubkey.asn1.h \
  crypto/rsaprivkey.asn1.c crypto/rsaprivkey.asn1.h \
  crypto/sm2signature.asn1.c crypto/sm2signature.asn1.h \
  crypto/ecrdsa_params.asn1.c crypto/ecrdsa_params.asn1.h \
  crypto/ecrdsa_pub_key.asn1.c crypto/ecrdsa_pub_key.asn1.h
```

## 7. 编译

```bash
make ARCH=arm64 CROSS_COMPILE=<toolchain-bin>/aarch64-none-linux-gnu- \
     KCFLAGS="-Wno-error" -j8 Image
```

产物：

```text
arch/arm64/boot/Image
```

静态验证：

```bash
strings arch/arm64/boot/Image | grep "using AC fallback"
strings arch/arm64/boot/Image | grep "using USB fallback"   # 应无输出
strings arch/arm64/boot/Image | grep "5.10.226 SMP mod_unload aarch64"
```

## 8. 部署

设置环境变量后运行：

```bash
export DEVICE_HOST='<user>@<device-ip>'
export SSH_PASSWORD='<ssh-password>'

./scripts/deploy.sh ./kernel_src_lf/arch/arm64/boot/Image
```

脚本会：

1. 检查当前 `/boot/Image` 是否为已知原版
2. 上传新 Image 并校验 MD5
3. 替换 `/boot/Image`
4. 校验失败时自动写回 `/boot/kernel-backup/Image.orig`

部署脚本**不会自动重启**，请自己确认后再重启。

## 9. 验证

重启后：

```bash
export DEVICE_HOST='<user>@<device-ip>'
export SSH_PASSWORD='<ssh-password>'
./scripts/verify.sh
```

插上充电器后应看到：

```text
VBUS present without extcon charger type; using AC fallback
```

电池电流应达到约 1.08–1.20 A。接近满电时会进入 CV 阶段，电流降到几百 mA 属正常。
