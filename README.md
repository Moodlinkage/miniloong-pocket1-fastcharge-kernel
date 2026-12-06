# MINILOONG Pocket 1 — dArkOS 快充内核补丁 / Fast-Charge Kernel Patch

让 MINILOONG Pocket 1 在 dArkOS 下的充电电流从约 200–300 mA 提升到约 1.1–1.2 A。
Boost the charging current on a MINILOONG Pocket 1 running dArkOS from ~200–300 mA to ~1.1–1.2 A.

这不是完整的 dArkOS 系统镜像，也不是需要刷入的“系统补丁包”。它是一组**内核源码补丁**和一套可复现的交叉编译 / 部署流程，用来生成替换 `/boot/Image` 的新内核。

This is **not** a full dArkOS image, nor a flashable "system patch pack". It is a set of **kernel source patches** plus a reproducible cross-compile / deploy workflow to build a new kernel that replaces `/boot/Image`.

---

## 中文 / English

本文件先给出中文版，随后是英文版，内容一一对应。
This file presents the Chinese version first, followed by the corresponding English version.

---

# 中文版

## 适用条件

- 设备：MINILOONG Pocket 1（RK3566 + RK817）
- 系统：dArkOS MINILOONG trixie 11182026（或内核配置相近的 5.10.226 版本）
- 内核：5.10.226
- 不需要修改 DTB，不需要替换 `/lib/modules/` 下的原厂模块

其他 dArkOS 版本或其他机型请先比对 `/proc/config.gz` 和 DTB，不要直接套用。

## 原理

dArkOS 的 RK817 充电驱动检测到 VBUS，但板子的 USB PHY 没有提供 SDP/DCP/CDP 充电器分类时，会走 `USB fallback`，硬编码按 **450 mA** 充电。DTB 里其实已经写了 `max_input_current = 1500 mA`，但这条路径没有用到它。

补丁把 fallback 从 `USB_TYPE_USB_CHARGER` 改为 `USB_TYPE_AC_CHARGER`，让驱动读取 DTB 里的 1500 mA 输入限流：

```diff
- charge->usb_charger = USB_TYPE_USB_CHARGER;
- rk817_charge_set_chrg_param(charge, USB_TYPE_USB_CHARGER);
+ charge->usb_charger = USB_TYPE_AC_CHARGER;
+ rk817_charge_set_chrg_param(charge, USB_TYPE_AC_CHARGER);
```

## 实测结果

| 项目                      | 改造前          | 改造后           |
| ----------------------- | ------------ | ------------- |
| 电池充电电流                  | 约 200–300 mA | 约 1.08–1.20 A |
| DTB `max_input_current` | 1500 mA（未生效） | 1500 mA（生效）   |
| WiFi / SSH              | 正常           | 正常            |
| 开机画面                    | 正常           | 正常            |

日志确认：

```text
rk817-charger: VBUS present without extcon charger type; using AC fallback
```

## 仓库内容

```text
patches/   内核源码补丁（git diff 格式）
configs/   原厂配置与最终可编译配置
scripts/   编译、部署、验证脚本
docs/      编译指南与排错时间线
LICENSE    GPL-2.0（内核补丁）
COPYING    Linux 内核 COPYING 说明
```

## 快速开始

1. 从官方 dArkOS 镜像提取 `Image`、`rk3566-miniloong.dtb`、`uInitrd` 和 `extlinux.conf`
2. 按 `docs/BUILD.md` 准备交叉编译环境和源码
3. 应用 `patches/` 下的补丁
4. 用 `configs/build.config` 作为 `.config`，**不要运行 `olddefconfig`**
5. 编译 `Image`
6. 用 `scripts/deploy.sh` 安全替换 `/boot/Image`
7. 重启后用 `scripts/verify.sh` 验证

详细说明见 `docs/BUILD.md`。

## 重要提醒

- 替换内核有风险，请先确认设备上有 `/boot/kernel-backup/Image.orig` 或 TF 卡里有原版镜像
- GCC 13.x 的 `olddefconfig` 会静默开启 GCC 6.3 时代不存在的 ABI 选项，导致开机画面偏移、WiFi 失效；本仓库的补丁和配置已规避这一点
- 原厂模块 `8723ds.ko` 不需要重编，vermagic 一致且 `CONFIG_MODVERSIONS` 关闭
- 请保留恢复手段，出问题立即写回原版 `Image`

## 许可与声明

- 内核补丁：GPL-2.0，见 `LICENSE`
- 文档：CC BY-SA 4.0
- 本项目与 MINILOONG、dArkOS 官方无关，不分发任何厂商镜像、二进制内核或专有模块
- 用户需自行从官方渠道获取 dArkOS 镜像及启动文件

---

# English Version

## Compatibility

- Device: MINILOONG Pocket 1 (RK3566 + RK817)
- OS: dArkOS MINILOONG trixie 11182026 (or a 5.10.226 build with a similar kernel config)
- Kernel: 5.10.226
- No DTB changes needed; do not replace the stock modules under `/lib/modules/`

For other dArkOS releases or other devices, compare `/proc/config.gz` and the DTB first — do not apply this blindly.

## How it works

The RK817 charger driver in dArkOS detects VBUS, but when the board's USB PHY does not report an SDP/DCP/CDP charger type, it falls back to `USB fallback` and hard-codes **450 mA**. The DTB already declares `max_input_current = 1500 mA`, but that value is not used on this path.

The patch changes the fallback from `USB_TYPE_USB_CHARGER` to `USB_TYPE_AC_CHARGER`, so the driver reads the 1500 mA input limit from the DTB:

```diff
- charge->usb_charger = USB_TYPE_USB_CHARGER;
- rk817_charge_set_chrg_param(charge, USB_TYPE_USB_CHARGER);
+ charge->usb_charger = USB_TYPE_AC_CHARGER;
+ rk817_charge_set_chrg_param(charge, USB_TYPE_AC_CHARGER);
```

## Measured results

| Item                    | Before        | After          |
| ----------------------- | ------------- | -------------- |
| Battery charge current  | ~200–300 mA   | ~1.08–1.20 A   |
| DTB `max_input_current` | 1500 mA (unused) | 1500 mA (active) |
| WiFi / SSH              | Working       | Working        |
| Boot logo               | Working       | Working        |

Confirmed in the log:

```text
rk817-charger: VBUS present without extcon charger type; using AC fallback
```

## Repository contents

```text
patches/   kernel source patches (git diff format)
configs/   factory config and final buildable config
scripts/   build, deploy and verify scripts
docs/      build guide and troubleshooting timeline
LICENSE    GPL-2.0 (kernel patches)
COPYING    Linux kernel COPYING notice
```

## Quick start

1. Extract `Image`, `rk3566-miniloong.dtb`, `uInitrd` and `extlinux.conf` from the official dArkOS image
2. Set up the cross-compile toolchain and sources as described in `docs/BUILD.md`
3. Apply the patches under `patches/`
4. Use `configs/build.config` as `.config` — **do not run `olddefconfig`**
5. Build `Image`
6. Use `scripts/deploy.sh` to replace `/boot/Image` safely
7. After reboot, verify with `scripts/verify.sh`

See `docs/BUILD.md` for full details.

## Important notes

- Replacing the kernel carries risk: make sure `/boot/kernel-backup/Image.orig` or an original image on TF card is available first
- GCC 13.x `olddefconfig` silently enables ABI options that did not exist in the GCC 6.3 era, causing boot-logo offset and broken WiFi; the patches and config here already avoid this
- The stock module `8723ds.ko` does not need rebuilding — vermagic matches and `CONFIG_MODVERSIONS` is disabled
- Always keep a recovery path; restore the original `Image` immediately if anything goes wrong

## License and disclaimer

- Kernel patches: GPL-2.0, see `LICENSE`
- Documentation: CC BY-SA 4.0
- This project is not affiliated with MINILOONG or dArkOS; it distributes no vendor images, binary kernels or proprietary modules
- Users must obtain the dArkOS image and boot files from official channels themselves
