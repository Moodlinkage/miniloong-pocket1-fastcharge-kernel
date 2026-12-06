# 补丁使用方法 / Patch Usage

本文件先给出中文版，随后是英文版，步骤一一对应。
This file presents the Chinese version first, followed by the corresponding English version.

---

# 中文版

## 适用于什么

这三个补丁作用于 **dArkOS 官方 kernel_5_10_226 源码**（Linux 5.10.226），目标设备是 **MINILOONG Pocket 1（RK3566 + RK817）**。

它们**不是**系统镜像，也**不是**可以直接刷入的二进制内核。它们是标准的 `diff -u` 源码补丁，需要在编译内核之前打到源码树上。

如果你想要的是“完整照做”的流程，请直接看 [BUILD.md](BUILD.md)；本文件只讲补丁本身怎么用。

## 补丁清单

| 文件 | 作用 | 是否必需 |
|---|---|---|
| `0001-rk817-ac-fallback.patch` | 核心快充修复：无 extcon 分类时改走 AC fallback，读取 DTB 的 1500 mA 输入限流（原来 USB fallback 写死 450 mA） | **必需** |
| `0002-fixdep-crlf.patch` | Windows 托管交叉编译器生成 CRLF `.d` 文件时，`fixdep` 报错的兼容修复 | Windows/MSYS2 编译必需；Linux 可跳过 |
| `0003-disable-gcc13-abi-options.patch` | 阻止 GCC 13 开启 GCC 6.3 时代不存在的 ABI / 代码生成选项，避免开机画面偏移和 WiFi 失效 | 使用 GCC 13 时必需 |

## 1. 准备源码

从 dArkOS 官方仓库获取内核源码：

```bash
git clone https://github.com/christianhaitian/kernel_5_10_226.git
```

在 Windows / MSYS2 下，直接 `checkout` 会因保留设备名 `aux.c` 失败。请用 `git archive` 导出：

```bash
git -c core.autocrlf=false -c core.eol=lf archive HEAD | tar -x -C ../kernel_src_lf
cd ../kernel_src_lf
```

`core.autocrlf=false` 和 `core.eol=lf` 用来避免 CRLF 导致 Kconfig 解析失败。

## 2. 先演练（推荐）

在真正打补丁前，先用 `--dry-run` 检查每一片是否能干净应用：

```bash
patch -p1 --dry-run < ../patches/0001-rk817-ac-fallback.patch
patch -p1 --dry-run < ../patches/0002-fixdep-crlf.patch
patch -p1 --dry-run < ../patches/0003-disable-gcc13-abi-options.patch
```

如果输出里有 `FAILED` 或提示 `Reversed (or previously applied) patch detected`，说明源码版本不匹配或补丁已经打过，不要继续硬打。

## 3. 正式应用

确认 dry-run 全部通过后，按顺序执行：

```bash
patch -p1 < ../patches/0001-rk817-ac-fallback.patch
patch -p1 < ../patches/0002-fixdep-crlf.patch
patch -p1 < ../patches/0003-disable-gcc13-abi-options.patch
```

成功后应看到类似：

```text
patching file drivers/power/supply/rk817_charger.c
patching file scripts/basic/fixdep.c
patching file arch/arm64/Kconfig
patching file kernel/trace/Kconfig
```

打完补丁后，请回到源码根目录，不要切换目录。

## 4. 打完补丁后必须注意的两件事

**第一，配置不能重新生成。**

请使用本仓库提供的最终配置：

```bash
cp ../configs/build.config .config
```

**绝对不要运行 `olddefconfig`。** GCC 13.2 会静默开启若干 GCC 6.3 时代不存在的选项，改变内核 ABI / 代码生成，导致开机画面偏移、WiFi 失效。详见 `docs/BUILD.md` 第 5 节。

如需无交互校验，只能用：

```bash
make ARCH=arm64 CROSS_COMPILE=<toolchain-bin>/aarch64-none-linux-gnu- syncconfig
```

**第二，禁用 dArkOS 自带的 gcc wrapper。**

它会把所有 warning 升级为 error，且使用 Python2 风格语法：

```bash
[ -f scripts/gcc-wrapper.py ] && mv scripts/gcc-wrapper.py scripts/gcc-wrapper.py.disabled
```

## 5. 编译、部署与验证（简要）

```bash
# 编译
make ARCH=arm64 CROSS_COMPILE=<toolchain-bin>/aarch64-none-linux-gnu- \
     KCFLAGS="-Wno-error" -j8 Image

# 静态验证：应能看到 AC fallback，且没有 USB fallback
strings arch/arm64/boot/Image | grep "using AC fallback"
strings arch/arm64/boot/Image | grep "using USB fallback"   # 应无输出

# 部署（脚本会校验 MD5，失败自动恢复原内核）
export DEVICE_HOST='<user>@<device-ip>'
export SSH_PASSWORD='<ssh-password>'
./scripts/deploy.sh ./arch/arm64/boot/Image

# 重启后验证
./scripts/verify.sh
```

插上充电器后应看到：

```text
VBUS present without extcon charger type; using AC fallback
```

电池电流应达到约 1.08–1.20 A。接近满电时进入 CV 阶段，电流降到几百 mA 属正常。

完整步骤、依赖安装、asn1 预生成和排错说明见 **[BUILD.md](BUILD.md)**。

## 常见问题

**Q：只打 `0001` 可以吗？**

可以。如果你在 Linux 下用 GCC 13 以外的编译器，`0002`、`0003` 可以跳过。核心快充修复只需要 `0001`。

**Q：补丁打不上怎么办？**

先用 `patch -p1 --dry-run` 确认。若提示已打过，用 `patch -p1 -R --dry-run` 反向检查；若源码版本不符，请使用 dArkOS 官方 `kernel_5_10_226` 仓库的同一提交。

**Q：改了 DTB 吗？**

没有。原厂 DTB 里 `max_input_current = 0x5dc (1500mA)` 本来就是对的；改造前走 USB fallback 写死 450 mA，所以读不到这个值。补丁只改驱动，不改 DTB。

---

# English Version

## What this is for

These three patches target the **official dArkOS kernel_5_10_226 source tree** (Linux 5.10.226) for the **MINILOONG Pocket 1 (RK3566 + RK817)**.

They are **not** a system image and **not** a flashable binary kernel. They are standard `diff -u` source patches that must be applied to the source tree before building the kernel.

For the full end-to-end procedure, see [BUILD.md](BUILD.md). This file only covers how to use the patches themselves.

## Patch list

| File | Purpose | Required? |
|---|---|---|
| `0001-rk817-ac-fallback.patch` | Core fast-charge fix: use the AC fallback when no extcon type is reported, so the DTB's 1500 mA input limit is honoured (the old USB fallback hard-coded 450 mA) | **Yes** |
| `0002-fixdep-crlf.patch` | fixdep compatibility when a Windows-hosted cross-compiler emits CRLF `.d` files | Yes on Windows/MSYS2; can skip on Linux |
| `0003-disable-gcc13-abi-options.patch` | Stops GCC 13 from enabling ABI/code-generation options that did not exist in the GCC 6.3 era, avoiding boot-logo offset and broken WiFi | Yes when using GCC 13 |

## 1. Prepare the source

Get the kernel source from the official dArkOS repository:

```bash
git clone https://github.com/christianhaitian/kernel_5_10_226.git
```

On Windows / MSYS2 a direct `checkout` fails on the reserved device name `aux.c`. Use `git archive` instead:

```bash
git -c core.autocrlf=false -c core.eol=lf archive HEAD | tar -x -C ../kernel_src_lf
cd ../kernel_src_lf
```

`core.autocrlf=false` and `core.eol=lf` prevent CRLF from breaking Kconfig parsing.

## 2. Dry run first (recommended)

Before actually applying, check that every hunk applies cleanly:

```bash
patch -p1 --dry-run < ../patches/0001-rk817-ac-fallback.patch
patch -p1 --dry-run < ../patches/0002-fixdep-crlf.patch
patch -p1 --dry-run < ../patches/0003-disable-gcc13-abi-options.patch
```

If you see `FAILED` or `Reversed (or previously applied) patch detected`, the source version does not match or the patch is already applied. Do not force it.

## 3. Apply

Once all dry runs pass, apply in order:

```bash
patch -p1 < ../patches/0001-rk817-ac-fallback.patch
patch -p1 < ../patches/0002-fixdep-crlf.patch
patch -p1 < ../patches/0003-disable-gcc13-abi-options.patch
```

You should see output like:

```text
patching file drivers/power/supply/rk817_charger.c
patching file scripts/basic/fixdep.c
patching file arch/arm64/Kconfig
patching file kernel/trace/Kconfig
```

Stay in the source root directory after patching.

## 4. Two things you must not skip after patching

**First, do not regenerate the config.**

Use the final config provided in this repo:

```bash
cp ../configs/build.config .config
```

**Never run `olddefconfig`.** GCC 13.2 silently enables options that did not exist in the GCC 6.3 era, changing the kernel ABI / code generation and causing boot-logo offset and broken WiFi. See section 5 of `docs/BUILD.md`.

For a non-interactive check, use only:

```bash
make ARCH=arm64 CROSS_COMPILE=<toolchain-bin>/aarch64-none-linux-gnu- syncconfig
```

**Second, disable dArkOS's gcc wrapper.**

It promotes every warning to an error and uses Python2-style syntax:

```bash
[ -f scripts/gcc-wrapper.py ] && mv scripts/gcc-wrapper.py scripts/gcc-wrapper.py.disabled
```

## 5. Build, deploy and verify (brief)

```bash
# Build
make ARCH=arm64 CROSS_COMPILE=<toolchain-bin>/aarch64-none-linux-gnu- \
     KCFLAGS="-Wno-error" -j8 Image

# Static check: AC fallback present, USB fallback absent
strings arch/arm64/boot/Image | grep "using AC fallback"
strings arch/arm64/boot/Image | grep "using USB fallback"   # should print nothing

# Deploy (MD5 checked; auto-restore on failure)
export DEVICE_HOST='<user>@<device-ip>'
export SSH_PASSWORD='<ssh-password>'
./scripts/deploy.sh ./arch/arm64/boot/Image

# Verify after reboot
./scripts/verify.sh
```

With a charger plugged in you should see:

```text
VBUS present without extcon charger type; using AC fallback
```

Battery current should reach roughly 1.08–1.20 A. Near full charge the battery enters the CV stage and the current drops to a few hundred mA — that is normal.

For full steps, dependency installation, asn1 pre-generation and troubleshooting, see **[BUILD.md](BUILD.md)**.

## FAQ

**Q: Can I apply only `0001`?**

Yes. If you build on Linux with a compiler other than GCC 13, `0002` and `0003` can be skipped. Only `0001` is needed for the fast-charge fix.

**Q: The patch will not apply. What now?**

Run `patch -p1 --dry-run` first. If it reports the patch is already applied, check with `patch -p1 -R --dry-run`. If the source version does not match, use the same commit of the official dArkOS `kernel_5_10_226` repository.

**Q: Was the DTB changed?**

No. The factory DTB already has `max_input_current = 0x5dc (1500mA)`; before the fix the driver took the USB fallback branch and hard-coded 450 mA, so it never used that value. The patch only changes the driver, not the DTB.
