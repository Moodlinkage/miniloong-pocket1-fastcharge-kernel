# MINILOONG Pocket 1 / dArkOS 内核编译与快充改造记录 / Kernel Build & Fast-Charge Timeline

本文件先给出中文版，随后是英文版，章节一一对应。
This file presents the Chinese version first, followed by the corresponding English version.

---

# 中文版

> 时间范围：2026-12-05 20:17 — 2026-12-06 10:25（GMT+8）  
> 设备：MINILOONG Pocket 1，SSH `<user>@<device-ip>`  
> 内核：dArkOS 5.10.226，aarch64  
> 说明：以下时间戳以工作区文件修改时间为准，精确到分钟；部分事件只保留到时间区间。

---

## 0. 一句话结果

把 RK817 充电驱动在无 extcon 充电器类型时的 fallback 从 `USB_TYPE_USB_CHARGER`（450mA）改成 `USB_TYPE_AC_CHARGER`（走 DTB 的 1500mA）；用 GCC 13.2 交叉编译内核时关闭 GCC 6.3 时代不存在的 ABI 新选项，最终成功部署。实测电池充电电流从约 200–300mA 提升到 **1.08–1.20A**。

---

## 1. 时间线总览

| 时间 | 事件 | 依据 |
|---|---|---|
| 12-05 20:17 | 开始充电改造，落地 DTB 改限流脚本 | `patch_dtb.sh` mtime |
| 12-05 20:30 | 开始改内核驱动 `rk817_charger.c` | `rk817_charger.c` mtime |
| 12-05 20:59 | 交叉工具链目录建立 | `toolchain/` mtime |
| 12-05 21:03 | 内核源码仓库克隆 | `kernel_5_10_226/` mtime |
| 12-05 21:25 | 第一次编译日志产出 | `build.log` mtime |
| 12-05 21:36–23:41 | 连续 7 轮排错编译 | `build2.log` — `build8.log` |
| 12-05 22:41 | 编译脚本定稿 | `build_kernel.sh` mtime |
| 12-05 23:41 | 得到可直接部署的补丁内核（MD5 `faa1c944…`） | `build8.log` |
| 12-06 00:13 | 模块重编尝试失败 | `build_modules.log` |
| 12-06 00:44 | 从掌机抓到原厂 `/proc/config.gz` | `factory_info/config.gz` |
| 12-06 09:22–09:51 | 用修复配置重新编译最终版内核 | `build_final.log`，耗时 29m15s |
| 12-06 09:51 | 最终 Image 产出，MD5 `8a17387c…` | `kernel_src_lf/arch/arm64/boot/Image` |
| 12-06 10:12 | SSH 连通，确认当前仍是原版内核 | SSH 会话 |
| 12-06 10:13 | 部署脚本修正（`/boot` 空间不足问题） | `deploy_fixed_kernel.sh` |
| 12-06 10:15 | 部署、重启、验证完成；插充电器实测 | SSH 会话与采样 |
| 12-06 10:24 | 再次检测电流，CV 末端约 660mA | SSH 会话 |

---

## 2. 环境准备（12-05 20:30 — 20:59）

### 2.1 MSYS2 环境

使用 MSYS2 的 login shell：

```bash
/c/msys64/usr/bin/bash.exe -lc ...
```

必须走 login shell，否则 `gcc` 的 include path 为空，连 `sys/types.h` 都找不到。

安装的包：

```bash
pacman -S make bc rsync bison flex dtc gcc perl diffutils
```

其中：

- `perl`：生成 `lib/oid_registry_data.c`
- `diffutils`：提供 `cmp`，kallsyms 一致性检查需要
- `dtc`：设备树编译

### 2.2 交叉编译器

一开始 `winget` 安装的是 `arm-none-eabi`，属于裸机工具链，不能编译 Linux 内核。后来改用 Arm 官方 AArch64 Linux 工具链：

```text
arm-gnu-toolchain-13.2.Rel1-mingw-w64-i686-aarch64-none-linux-gnu.zip
```

路径：

```text
toolchain/arm-gnu-toolchain-13.2.Rel1-mingw-w64-i686-aarch64-none-linux-gnu/bin/aarch64-none-linux-gnu-gcc.exe
```

版本：

```text
aarch64-none-linux-gnu-gcc.exe (Arm GNU Toolchain 13.2.rel1 (Build arm-13.7)) 13.2.1 20231009
```

### 2.3 代理下载

默认代理 `<default-proxy>` 只有约 23KB/s；切换到用户自己的代理 `<your-proxy>:<port>` 后约 853KB/s：

```bash
curl --proxy http://<your-proxy>:<port> ...
git -c http.proxy=http://<your-proxy>:<port> \
    -c https.proxy=http://<your-proxy>:<port> clone ...
```

---

## 3. 源码获取与整理（12-05 21:03 — 21:25）

源码仓库：

```text
https://github.com/christianhaitian/kernel_5_10_226.git (master)
```

### 3.1 Windows 保留文件名问题

直接 `git clone` 会失败：

```text
error: invalid path 'drivers/gpu/drm/nouveau/nvkm/subdev/i2c/aux.c'
```

`aux` 是 Windows 保留设备名。改用 `git archive` 导出：

```bash
git -c core.autocrlf=false -c core.eol=lf archive HEAD | tar -x
```

导出到 `kernel_src_lf/`。`core.autocrlf=false` 和 `core.eol=lf` 是为了避免 CRLF 让 Kconfig 解析失败。

### 3.2 漏文件问题

`tar` 遇到符号链接权限问题会提前退出，漏掉 41 个文件。用 `sync_missing.py` 对比 git 对象树和磁盘文件，把缺失文件补齐；其中 `linux-event-codes.h` 是符号链接，单独处理。

---

## 4. 配置来源与最终配置（12-05 21:25；12-06 00:44）

### 4.1 原厂配置

从掌机抓取：

```bash
ssh <user>@<device-ip> "cat /proc/config.gz" > factory_info/config.gz
gzip -dc factory_info/config.gz > factory_info/config
```

原厂配置 7229 行，编译器信息：

```text
aarch64-linux-gnu-gcc (Linaro GCC 6.3-2017.05) 6.3.1 20170404
GNU ld (Linaro_Binutils-2017.05) 2.27.0.20161019
```

### 4.2 `olddefconfig` 陷阱

第一次用 GCC 13.2 跑 `olddefconfig`，配置从 7229 行变成 7260 行，静默开启了 GCC 6.3 时代不存在的 6 个选项：

```text
CONFIG_ARM64_PTR_AUTH
CONFIG_ARM64_MTE
CONFIG_ARM64_TLB_RANGE
CONFIG_STACKPROTECTOR_PER_TASK
CONFIG_DYNAMIC_FTRACE_WITH_REGS
CONFIG_FTRACE_MCOUNT_USE_PATCHABLE_FUNCTION_ENTRY
```

原厂使用的是：

```text
CONFIG_FTRACE_MCOUNT_USE_RECORDMCOUNT=y
```

这些选项改变 ABI / 代码生成（PAC 指针认证、MTE 内存标记、栈保护 TLS 布局、ftrace 插桩方式），是后来两次部署失败的真正根因。

### 4.3 最终配置策略

最终没有再用 `olddefconfig`，而是：

1. 用 `.config.gcc13_backup`（完整的 7260 行）作基底
2. 显式关闭上述 6 个选项
3. 只跑 `syncconfig` 验证，无报错
4. 确认：

```text
CONFIG_FTRACE_MCOUNT_USE_RECORDMCOUNT=y
# CONFIG_LOCALVERSION_AUTO is not set
# CONFIG_MODVERSIONS is not set
```

---

## 5. 代码修改

### 5.1 快充核心补丁（12-05 20:30）

文件：`kernel_src_lf/drivers/power/supply/rk817_charger.c`

原逻辑：

```c
charge->usb_charger = USB_TYPE_USB_CHARGER;
rk817_charge_set_chrg_param(charge, USB_TYPE_USB_CHARGER);
```

改后：

```c
charge->usb_charger = USB_TYPE_AC_CHARGER;
rk817_charge_set_chrg_param(charge, USB_TYPE_AC_CHARGER);
```

原理：RK817 检测到 VBUS 但没有 extcon 充电器类型时，原逻辑走 USB fallback，硬编码 450mA；改成 AC 后走 DTB 的 `max_input_current=1500mA`。

### 5.2 Windows 编译兼容补丁（12-05 21:25 — 22:41）

**fixdep.c**

Windows 托管交叉编译器生成的 `.d` 文件是 CRLF，原版 fixdep 不认 `\r`，报：

```text
fixdep: error opening file: \r: No such file or directory
```

在 `parse_dep_file()` 里把 `\r` 当空白跳过：

```c
while (*m == ' ' || *m == '\\' || *m == '\n' || *m == '\r')
    m++;
```

**gcc-wrapper.py**

dArkOS 自带的 `scripts/gcc-wrapper.py` 会把 warning 升级成 error，且是 Python2 风格。改名为 `gcc-wrapper.py.disabled`，让 Makefile 的 wildcard 检测不到，直接使用 `CROSS_COMPILE gcc`。

### 5.3 ABI 修复（12-06 00:44 — 09:51）

源码级改 Kconfig，防止 GCC13 再启用破坏性选项：

- `arch/arm64/Kconfig`：

```kconfig
config STACKPROTECTOR_PER_TASK
    def_bool n
    depends on STACKPROTECTOR && CC_HAVE_STACKPROTECTOR_SYSREG
```

- `kernel/trace/Kconfig`：

```kconfig
config DYNAMIC_FTRACE_WITH_REGS
    def_bool n
    depends on DYNAMIC_FTRACE
    depends on HAVE_DYNAMIC_FTRACE_WITH_REGS

config FTRACE_MCOUNT_USE_PATCHABLE_FUNCTION_ENTRY
    bool
    depends on CC_IS_CLANG
    depends on FTRACE_MCOUNT_RECORD
```

---

## 6. 编译过程（12-05 21:25 — 23:41；12-06 09:22 — 09:51）

### 6.1 最终编译命令

`build_kernel.sh` 的 `build` 分支：

```bash
SRC=<workspace>/kernel_src_lf
TC=<workspace>/toolchain/arm-gnu-toolchain-13.2.Rel1-mingw-w64-i686-aarch64-none-linux-gnu/bin

cd "$SRC"

make ARCH=arm64 CROSS_COMPILE="$TC/aarch64-none-linux-gnu-" \
     KCFLAGS="-Wno-error" -j8 Image
```

`KCFLAGS="-Wno-error"` 用来把 GCC13 比 GCC6.3 多出的新警告降级，避免老代码被 `-Werror` 中断。

### 6.2 编译阶段

1. `prepare` / `scripts`：生成 fixdep、asn1_compiler 等 host 工具
2. asn1 文件生成：并行有竞态，提前手动预生成 `rsapubkey.asn1.c/.h`、`rsaprivkey.asn1.c/.h`、`sm2signature.asn1.c/.h`、`ecrdsa_params.asn1.c/.h`、`ecrdsa_pub_key.asn1.c/.h`
3. 编译子系统，链接 `vmlinux`
4. kallsyms 两轮：`LD .tmp_vmlinux.kallsyms1` → `KSYMS` → `AS` → `LD .tmp_vmlinux.kallsyms2` → `LD vmlinux`
5. `SORTTAB vmlinux`
6. `SYSMAP System.map`
7. `OBJCOPY arch/arm64/boot/Image`

`build_final.log` 末尾：

```text
LD      vmlinux
SORTTAB vmlinux
SYSMAP  System.map
OBJCOPY arch/arm64/boot/Image
```

### 6.3 错误与修复汇总

| 时间 | 错误 | 原因 | 修复 |
|---|---|---|---|
| 21:25 | `aux.c` checkout 失败 | Windows 保留设备名 | `git archive` |
| 21:25 | Kconfig 不认 `\r` | CRLF | 重新导出 LF 源码树 |
| 21:36 | `fixdep: \r: No such file` | 交叉编译器生成 CRLF `.d` | 改 fixdep.c |
| 21:39 | `as-version.sh` 失败 | gcc-wrapper / MSYS2 参数转换 | 禁用 wrapper，不设 `MSYS2_ARG_CONV_EXCL` |
| 21:45 | GCC13 warning 变 error | `-Werror` | `KCFLAGS="-Wno-error"` |
| 22:09 | 缺 `crypto/rsapubkey.asn1.c` | 并行竞态 | 手动预生成 asn1 |
| 22:41 | `perl: 未找到` | 缺包 | `pacman -S perl` |
| 23:27 | `cmp: 未找到` / kallsyms 不一致 | 缺 diffutils | `pacman -S diffutils` |
| 23:41 | 漏 41 个头文件 | tar 遇符号链接退出 | `sync_missing.py` 补齐 |

---

## 7. 模块重编尝试（12-06 00:13）

命令：

```bash
make ARCH=arm64 CROSS_COMPILE="$TC/aarch64-none-linux-gnu-" \
     KCFLAGS="-Wno-error" -j8 modules
make ... modules_install INSTALL_MOD_PATH="$STAGING"
```

失败点：

```text
drivers/net/wireless/rockchip_wlan/rtl8723ds/hal/hal_btcoex.c:143:1:
error: unknown type name 'BTC_OFFLOAD'
drivers/net/wireless/rockchip_wlan/rtl8723ds/hal/hal_btcoex.c:205:18:
error: 'COMP_MAX' undeclared
```

原因：`CONFIG_BT_COEXIST=y` 时进入的代码路径，在 MSYS2 编译环境下缺定义；原厂 GCC 6.3 能编过。

后来确认不需要重编模块：

- 原厂模块 vermagic：`5.10.226 SMP mod_unload aarch64`
- 新内核 vermagic 一致
- `CONFIG_MODVERSIONS` 关闭
- 从 `8723ds.ko` 提取 190 个依赖符号，与新内核导出符号对比只缺 `__stack_chk_guard`、`_mcount`，都不是真实内核依赖

所以最终只换 `Image`，保留原厂模块。

---

## 8. 两次部署失败与恢复（12-05 23:41 — 12-06 00:44）

前两次部署的 Image：

```text
MD5: faa1c94457db0aac57be4a90f8a36da7
```

静态检查全部通过：vermagic 一致、MODVERSIONS 关闭、配置功能项当时误判一致、模块依赖符号匹配。

但部署后：

- WiFi 无法扫描、无法开启
- SSH 断连
- 开机第一画面偏移（用户观察到）

两次都通过 TF 卡写回原版内核恢复：

```text
/boot/kernel-backup/Image.orig
MD5: b8f195da2cf2d9681b1126def4a7f41a
```

**根因确认**：抓取原厂 `/proc/config.gz` 后逐行对比，发现 GCC13 的 `olddefconfig` 自动开启了第 4.2 节列出的 6 个 ABI 选项。画面偏移是关键线索——只换 Image 不换 DTB，同一 DTB 下新 Image 画面偏移，说明问题在 Image 本身的 ABI/代码生成。

---

## 9. 最终部署与验证（12-06 10:12 — 10:25）

### 9.1 部署前检查

SSH 连通后确认：

```text
/boot/Image                = b8f195da2cf2d9681b1126def4a7f41a
/boot/kernel-backup/Image.orig = b8f195da2cf2d9681b1126def4a7f41a
```

### 9.2 部署过程中的小坑

`deploy_fixed_kernel.sh` 最初想在 `/boot` 再做一份 `Image.pre-fixed` 备份，但 `/boot` 分区只有 98M 且几乎写满：

```text
cp: error copying '/boot/Image' to '/boot/kernel-backup/Image.pre-fixed':
No space left on device
```

处理：

1. 删除未完成的 9.3M 碎片
2. 修改脚本，依赖已有的 `Image.orig`，不再重复复制

### 9.3 部署结果

```text
DEPLOY_OK md5=8a17387ceae8a5636c5577c0c63ed855
```

重启后验证：

```text
Linux miniloong 5.10.226 #3 SMP Sun Dec 6 09:50:26 CST 2026 aarch64
8a17387ceae8a5636c5577c0c63ed855  /boot/Image
```

- `8723ds` 模块已加载
- `wlan0` UP
- 扫描到 19 个 AP
- SSH 稳定
- 无 `version magic` / `Unknown symbol` / 模块探测失败日志

### 9.4 充电实测

插上充电器后 dmesg：

```text
[   60.564705] rk817-charger rk817-charger: charger detect: plugin=1 usb=0 sdp=0 dcp=0 cdp=0
[   60.565693] rk817-charger rk817-charger: VBUS present without extcon charger type; using AC fallback
```

30 秒电流采样：

```text
10:15:24 1202000 uA
10:15:26 1110000 uA
...
10:15:52 1084000 uA
```

即 **1.08–1.20A**，约为改造前的 4 倍。

10:24 再次检测时电池已 99%，进入 CV 末端：

```text
current ≈ 651–665 mA
voltage ≈ 4.234–4.248 V
temp = 18.8 °C
```

这是正常降流，不是限流问题。

---

## 10. 最终状态

| 项目 | 状态 |
|---|---|
| 内核 | 修复版 `5.10.226 #3`，MD5 `8a17387ceae8a5636c5577c0c63ed855` |
| 原版内核备份 | `/boot/kernel-backup/Image.orig`，MD5 `b8f195da2cf2d9681b1126def4a7f41a` |
| DTB | 原版未改，`max_input_current=0x5dc (1500mA)`，`max_chrg_current=0x7d0 (2000mA)` |
| 模块 | 原厂 `/lib/modules/5.10.226/`，未替换 |
| WiFi | 正常，扫描 19 个 AP |
| SSH | 正常 |
| 充电电流 | 峰值 1.08–1.20A |
| 用户决定 | 暂不上调 DTB 到 1800/2000mA |

---

## 11. 关键文件清单

| 文件 | 作用 |
|---|---|
| `kernel_src_lf/` | 最终使用的 LF 源码树 |
| `kernel_src_lf/arch/arm64/boot/Image` | 最终内核产物 |
| `kernel_src_lf/drivers/power/supply/rk817_charger.c` | 快充补丁 |
| `kernel_src_lf/scripts/basic/fixdep.c` | Windows CRLF 兼容补丁 |
| `kernel_src_lf/arch/arm64/Kconfig` | 关闭 `STACKPROTECTOR_PER_TASK` |
| `kernel_src_lf/kernel/trace/Kconfig` | 关闭 ftrace ABI 新选项 |
| `kernel_src_lf/.config.gcc13_backup` | 完整 7260 行配置基底 |
| `factory_info/config` | 原厂 7229 行运行配置 |
| `firmware_extract/boot/Image` | 从官方镜像提取的原版内核，双保险 |
| `build_kernel.sh` | 编译脚本 |
| `deploy_fixed_kernel.sh` | 安全部署脚本 |
| `verify_fixed_kernel.sh` | 重启后验证脚本 |
| `sync_missing.py` | 补齐 tar 漏掉的 41 个文件 |

---

## 12. 经验教训

1. **老 Rockchip 内核对编译器版本极其敏感**。同样的源码和配置，只要 `olddefconfig` 在新编译器下多开几个 ABI 选项，就能导致画面偏移和 WiFi 失效。
2. **静态兼容性检查不能预测运行时行为**。vermagic、MODVERSIONS、符号依赖全对了，内核仍可能因为 PAC/MTE/栈保护/ftrace 插桩变化而异常。
3. **用户观察到的“开机第一画面偏移”是最有价值的线索**，直接把排查方向从 WiFi 模块引到了内核 ABI。
4. Windows 下编译 Linux 内核的主要麻烦不是代码，而是 CRLF、保留文件名、符号链接、缺 Unix 工具这些环境问题。
5. 真正解决充电慢的代码只有一行，剩下十几个小时全花在让编译器别引入原厂没有的特性上。

---

# English Version

> Time range: 2026-12-05 20:17 — 2026-12-06 10:25 (GMT+8)  
> Device: MINILOONG Pocket 1, SSH `<user>@<device-ip>`  
> Kernel: dArkOS 5.10.226, aarch64  
> Note: timestamps below are based on workspace file mtimes, accurate to the minute; some events are only recorded as a time range.

---

## 0. Result in one sentence

Changed the RK817 charger fallback when no extcon charger type is reported from `USB_TYPE_USB_CHARGER` (450 mA) to `USB_TYPE_AC_CHARGER` (uses the DTB's 1500 mA); disabled ABI options new to GCC 13.2 that did not exist in the GCC 6.3 era, and successfully deployed. Measured battery charge current improved from ~200–300 mA to **1.08–1.20 A**.

---

## 1. Timeline overview

| Time | Event | Evidence |
|---|---|---|
| 12-05 20:17 | Started the charging work; wrote the DTB current-limit script | `patch_dtb.sh` mtime |
| 12-05 20:30 | Started editing the kernel driver `rk817_charger.c` | `rk817_charger.c` mtime |
| 12-05 20:59 | Cross-toolchain directory created | `toolchain/` mtime |
| 12-05 21:03 | Kernel source repo cloned | `kernel_5_10_226/` mtime |
| 12-05 21:25 | First build log produced | `build.log` mtime |
| 12-05 21:36–23:41 | Seven consecutive rounds of troubleshooting builds | `build2.log` — `build8.log` |
| 12-05 22:41 | Build script finalized | `build_kernel.sh` mtime |
| 12-05 23:41 | Deployable patched kernel obtained (MD5 `faa1c944…`) | `build8.log` |
| 12-06 00:13 | Module rebuild attempt failed | `build_modules.log` |
| 12-06 00:44 | Factory `/proc/config.gz` pulled from the handheld | `factory_info/config.gz` |
| 12-06 09:22–09:51 | Final kernel rebuilt with the corrected config | `build_final.log`, 29m15s |
| 12-06 09:51 | Final Image produced, MD5 `8a17387c…` | `kernel_src_lf/arch/arm64/boot/Image` |
| 12-06 10:12 | SSH connected; confirmed the stock kernel was still installed | SSH session |
| 12-06 10:13 | Deploy script fixed (insufficient `/boot` space) | `deploy_fixed_kernel.sh` |
| 12-06 10:15 | Deploy, reboot, verify completed; measured with charger plugged in | SSH session and sampling |
| 12-06 10:24 | Current rechecked; ~660 mA at the end of the CV stage | SSH session |

---

## 2. Environment setup (12-05 20:30 — 20:59)

### 2.1 MSYS2 environment

Use the MSYS2 login shell:

```bash
/c/msys64/usr/bin/bash.exe -lc ...
```

The login shell is mandatory; otherwise `gcc` has an empty include path and cannot even find `sys/types.h`.

Packages installed:

```bash
pacman -S make bc rsync bison flex dtc gcc perl diffutils
```

- `perl`: generates `lib/oid_registry_data.c`
- `diffutils`: provides `cmp`, needed by the kallsyms consistency check
- `dtc`: device tree compiler

### 2.2 Cross-compiler

Initially `winget` installed `arm-none-eabi`, a bare-metal toolchain that cannot build a Linux kernel. Switched to Arm's official AArch64 Linux toolchain:

```text
arm-gnu-toolchain-13.2.Rel1-mingw-w64-i686-aarch64-none-linux-gnu.zip
```

Path:

```text
toolchain/arm-gnu-toolchain-13.2.Rel1-mingw-w64-i686-aarch64-none-linux-gnu/bin/aarch64-none-linux-gnu-gcc.exe
```

Version:

```text
aarch64-none-linux-gnu-gcc.exe (Arm GNU Toolchain 13.2.rel1 (Build arm-13.7)) 13.2.1 20231009
```

### 2.3 Proxy download

The default proxy `<default-proxy>` managed only ~23 KB/s; switching to the user's own proxy `<your-proxy>:<port>` gave ~853 KB/s:

```bash
curl --proxy http://<your-proxy>:<port> ...
git -c http.proxy=http://<your-proxy>:<port> \
    -c https.proxy=http://<your-proxy>:<port> clone ...
```

---

## 3. Getting and preparing the source (12-05 21:03 — 21:25)

Source repo:

```text
https://github.com/christianhaitian/kernel_5_10_226.git (master)
```

### 3.1 Windows reserved filename problem

A direct `git clone` fails:

```text
error: invalid path 'drivers/gpu/drm/nouveau/nvkm/subdev/i2c/aux.c'
```

`aux` is a Windows reserved device name. Use `git archive` instead:

```bash
git -c core.autocrlf=false -c core.eol=lf archive HEAD | tar -x
```

Export to `kernel_src_lf/`. `core.autocrlf=false` and `core.eol=lf` avoid CRLF breaking Kconfig parsing.

### 3.2 Missing files

`tar` exits early on symlink permission problems and missed 41 files. `sync_missing.py` compared the git object tree with files on disk and restored the missing ones; `linux-event-codes.h` is a symlink and was handled separately.

---

## 4. Config source and final config (12-05 21:25; 12-06 00:44)

### 4.1 Factory config

Pulled from the handheld:

```bash
ssh <user>@<device-ip> "cat /proc/config.gz" > factory_info/config.gz
gzip -dc factory_info/config.gz > factory_info/config
```

The factory config has 7229 lines; compiler info:

```text
aarch64-linux-gnu-gcc (Linaro GCC 6.3-2017.05) 6.3.1 20170404
GNU ld (Linaro_Binutils-2017.05) 2.27.0.20161019
```

### 4.2 The `olddefconfig` trap

The first time `olddefconfig` was run with GCC 13.2, the config grew from 7229 to 7260 lines and silently enabled six options that did not exist in the GCC 6.3 era:

```text
CONFIG_ARM64_PTR_AUTH
CONFIG_ARM64_MTE
CONFIG_ARM64_TLB_RANGE
CONFIG_STACKPROTECTOR_PER_TASK
CONFIG_DYNAMIC_FTRACE_WITH_REGS
CONFIG_FTRACE_MCOUNT_USE_PATCHABLE_FUNCTION_ENTRY
```

The factory build uses:

```text
CONFIG_FTRACE_MCOUNT_USE_RECORDMCOUNT=y
```

These options change the ABI / code generation (PAC pointer authentication, MTE memory tagging, stack-protector TLS layout, ftrace instrumentation) and were the true root cause of the two failed deployments.

### 4.3 Final config strategy

`olddefconfig` was not used again. Instead:

1. Used `.config.gcc13_backup` (the complete 7260-line config) as the base
2. Explicitly disabled the six options above
3. Ran only `syncconfig` for validation, with no errors
4. Confirmed:

```text
CONFIG_FTRACE_MCOUNT_USE_RECORDMCOUNT=y
# CONFIG_LOCALVERSION_AUTO is not set
# CONFIG_MODVERSIONS is not set
```

---

## 5. Code changes

### 5.1 Core fast-charge patch (12-05 20:30)

File: `kernel_src_lf/drivers/power/supply/rk817_charger.c`

Original logic:

```c
charge->usb_charger = USB_TYPE_USB_CHARGER;
rk817_charge_set_chrg_param(charge, USB_TYPE_USB_CHARGER);
```

After the change:

```c
charge->usb_charger = USB_TYPE_AC_CHARGER;
rk817_charge_set_chrg_param(charge, USB_TYPE_AC_CHARGER);
```

Rationale: when RK817 detects VBUS but no extcon charger type, the original path uses USB fallback with a hard-coded 450 mA; AC fallback uses the DTB's `max_input_current=1500mA`.

### 5.2 Windows build compatibility patch (12-05 21:25 — 22:41)

**fixdep.c**

The Windows-hosted cross-compiler emits CRLF `.d` files; stock fixdep does not understand `\r` and reports:

```text
fixdep: error opening file: \r: No such file or directory
```

Treat `\r` as whitespace in `parse_dep_file()`:

```c
while (*m == ' ' || *m == '\\' || *m == '\n' || *m == '\r')
    m++;
```

**gcc-wrapper.py**

dArkOS ships `scripts/gcc-wrapper.py`, which promotes warnings to errors and uses Python2-style syntax. Renaming it to `gcc-wrapper.py.disabled` keeps the Makefile wildcard from finding it, so plain `CROSS_COMPILE gcc` is used.

### 5.3 ABI fix (12-06 00:44 — 09:51)

Kconfig was edited at source level to prevent GCC 13 from re-enabling the harmful options:

- `arch/arm64/Kconfig`:

```kconfig
config STACKPROTECTOR_PER_TASK
    def_bool n
    depends on STACKPROTECTOR && CC_HAVE_STACKPROTECTOR_SYSREG
```

- `kernel/trace/Kconfig`:

```kconfig
config DYNAMIC_FTRACE_WITH_REGS
    def_bool n
    depends on DYNAMIC_FTRACE
    depends on HAVE_DYNAMIC_FTRACE_WITH_REGS

config FTRACE_MCOUNT_USE_PATCHABLE_FUNCTION_ENTRY
    bool
    depends on CC_IS_CLANG
    depends on FTRACE_MCOUNT_RECORD
```

---

## 6. Build process (12-05 21:25 — 23:41; 12-06 09:22 — 09:51)

### 6.1 Final build command

The `build` branch of `build_kernel.sh`:

```bash
SRC=<workspace>/kernel_src_lf
TC=<workspace>/toolchain/arm-gnu-toolchain-13.2.Rel1-mingw-w64-i686-aarch64-none-linux-gnu/bin

cd "$SRC"

make ARCH=arm64 CROSS_COMPILE="$TC/aarch64-none-linux-gnu-" \
     KCFLAGS="-Wno-error" -j8 Image
```

`KCFLAGS="-Wno-error"` downgrades the new warnings GCC 13 emits compared with GCC 6.3, so old code is not aborted by `-Werror`.

### 6.2 Build stages

1. `prepare` / `scripts`: generate host tools such as fixdep and asn1_compiler
2. asn1 generation: racy under parallel builds, so pre-generate `rsapubkey.asn1.c/.h`, `rsaprivkey.asn1.c/.h`, `sm2signature.asn1.c/.h`, `ecrdsa_params.asn1.c/.h`, `ecrdsa_pub_key.asn1.c/.h`
3. Compile subsystems and link `vmlinux`
4. kallsyms in two rounds: `LD .tmp_vmlinux.kallsyms1` → `KSYMS` → `AS` → `LD .tmp_vmlinux.kallsyms2` → `LD vmlinux`
5. `SORTTAB vmlinux`
6. `SYSMAP System.map`
7. `OBJCOPY arch/arm64/boot/Image`

End of `build_final.log`:

```text
LD      vmlinux
SORTTAB vmlinux
SYSMAP  System.map
OBJCOPY arch/arm64/boot/Image
```

### 6.3 Errors and fixes

| Time | Error | Cause | Fix |
|---|---|---|---|
| 21:25 | `aux.c` checkout failed | Windows reserved device name | `git archive` |
| 21:25 | Kconfig does not accept `\r` | CRLF | Re-export an LF source tree |
| 21:36 | `fixdep: \r: No such file` | Cross-compiler emits CRLF `.d` | Patch fixdep.c |
| 21:39 | `as-version.sh` failed | gcc-wrapper / MSYS2 argument conversion | Disable wrapper; do not set `MSYS2_ARG_CONV_EXCL` |
| 21:45 | GCC 13 warnings became errors | `-Werror` | `KCFLAGS="-Wno-error"` |
| 22:09 | Missing `crypto/rsapubkey.asn1.c` | Parallel race | Pre-generate asn1 files |
| 22:41 | `perl: not found` | Missing package | `pacman -S perl` |
| 23:27 | `cmp: not found` / kallsyms mismatch | Missing diffutils | `pacman -S diffutils` |
| 23:41 | 41 headers missing | tar exited on a symlink | Restore with `sync_missing.py` |

---

## 7. Module rebuild attempt (12-06 00:13)

Commands:

```bash
make ARCH=arm64 CROSS_COMPILE="$TC/aarch64-none-linux-gnu-" \
     KCFLAGS="-Wno-error" -j8 modules
make ... modules_install INSTALL_MOD_PATH="$STAGING"
```

Failure:

```text
drivers/net/wireless/rockchip_wlan/rtl8723ds/hal/hal_btcoex.c:143:1:
error: unknown type name 'BTC_OFFLOAD'
drivers/net/wireless/rockchip_wlan/rtl8723ds/hal/hal_btcoex.c:205:18:
error: 'COMP_MAX' undeclared
```

Cause: with `CONFIG_BT_COEXIST=y`, a code path is reached whose definitions are missing under MSYS2; the factory GCC 6.3 build compiles it fine.

It was later confirmed that no module rebuild is needed:

- Factory module vermagic: `5.10.226 SMP mod_unload aarch64`
- New kernel vermagic matches
- `CONFIG_MODVERSIONS` is disabled
- 190 dependency symbols extracted from `8723ds.ko`; compared with the new kernel's exported symbols, only `__stack_chk_guard` and `_mcount` were missing, neither a real kernel dependency

So in the end only `Image` was replaced and the factory modules were kept.

---

## 8. Two failed deployments and recovery (12-05 23:41 — 12-06 00:44)

The Image used in the first two deployments:

```text
MD5: faa1c94457db0aac57be4a90f8a36da7
```

All static checks passed: matching vermagic, MODVERSIONS disabled, feature config mistakenly judged identical, matching module dependency symbols.

But after deployment:

- WiFi could not scan or be enabled
- SSH dropped
- The first boot logo was offset (observed by the user)

Both times the stock kernel was restored via TF card:

```text
/boot/kernel-backup/Image.orig
MD5: b8f195da2cf2d9681b1126def4a7f41a
```

**Root cause confirmed**: after pulling the factory `/proc/config.gz` and comparing line by line, the six ABI options listed in section 4.2 that GCC 13's `olddefconfig` enabled automatically were found. The logo offset was the key clue — only Image was replaced, not the DTB; with the same DTB, a new Image produced an offset logo, so the problem lay in the Image's ABI/code generation itself.

---

## 9. Final deployment and verification (12-06 10:12 — 10:25)

### 9.1 Pre-deploy check

After SSH connected:

```text
/boot/Image                = b8f195da2cf2d9681b1126def4a7f41a
/boot/kernel-backup/Image.orig = b8f195da2cf2d9681b1126def4a7f41a
```

### 9.2 A snag during deployment

`deploy_fixed_kernel.sh` initially wanted to make another backup, `Image.pre-fixed`, under `/boot`, but the `/boot` partition is only 98 MB and nearly full:

```text
cp: error copying '/boot/Image' to '/boot/kernel-backup/Image.pre-fixed':
No space left on device
```

Handling:

1. Deleted the incomplete 9.3 MB fragment
2. Updated the script to rely on the existing `Image.orig` instead of copying again

### 9.3 Deployment result

```text
DEPLOY_OK md5=8a17387ceae8a5636c5577c0c63ed855
```

Verification after reboot:

```text
Linux miniloong 5.10.226 #3 SMP Sun Dec 6 09:50:26 CST 2026 aarch64
8a17387ceae8a5636c5577c0c63ed855  /boot/Image
```

- `8723ds` module loaded
- `wlan0` UP
- 19 APs found
- SSH stable
- No `version magic` / `Unknown symbol` / module probe failure logs

### 9.4 Charging measurement

dmesg after plugging in the charger:

```text
[   60.564705] rk817-charger rk817-charger: charger detect: plugin=1 usb=0 sdp=0 dcp=0 cdp=0
[   60.565693] rk817-charger rk817-charger: VBUS present without extcon charger type; using AC fallback
```

30-second current sampling:

```text
10:15:24 1202000 uA
10:15:26 1110000 uA
...
10:15:52 1084000 uA
```

That is **1.08–1.20 A**, about 4× the pre-fix current.

At 10:24 the battery was at 99%, in the final CV stage:

```text
current ≈ 651–665 mA
voltage ≈ 4.234–4.248 V
temp = 18.8 °C
```

This is normal current tapering, not a current-limit problem.

---

## 10. Final state

| Item | State |
|---|---|
| Kernel | Fixed `5.10.226 #3`, MD5 `8a17387ceae8a5636c5577c0c63ed855` |
| Stock kernel backup | `/boot/kernel-backup/Image.orig`, MD5 `b8f195da2cf2d9681b1126def4a7f41a` |
| DTB | Stock, unchanged: `max_input_current=0x5dc (1500mA)`, `max_chrg_current=0x7d0 (2000mA)` |
| Modules | Factory `/lib/modules/5.10.226/`, not replaced |
| WiFi | Working, 19 APs found |
| SSH | Working |
| Charging current | Peak 1.08–1.20 A |
| User decision | Do not raise the DTB to 1800/2000 mA for now |

---

## 11. Key file list

| File | Purpose |
|---|---|
| `kernel_src_lf/` | Final LF source tree used |
| `kernel_src_lf/arch/arm64/boot/Image` | Final kernel image |
| `kernel_src_lf/drivers/power/supply/rk817_charger.c` | Fast-charge patch |
| `kernel_src_lf/scripts/basic/fixdep.c` | Windows CRLF compatibility patch |
| `kernel_src_lf/arch/arm64/Kconfig` | Disables `STACKPROTECTOR_PER_TASK` |
| `kernel_src_lf/kernel/trace/Kconfig` | Disables new ftrace ABI options |
| `kernel_src_lf/.config.gcc13_backup` | Complete 7260-line config base |
| `factory_info/config` | Factory 7229-line runtime config |
| `firmware_extract/boot/Image` | Stock kernel extracted from the official image, as a second safety net |
| `build_kernel.sh` | Build script |
| `deploy_fixed_kernel.sh` | Safe deploy script |
| `verify_fixed_kernel.sh` | Post-reboot verification script |
| `sync_missing.py` | Restores the 41 files tar missed |

---

## 12. Lessons learned

1. **Old Rockchip kernels are extremely sensitive to compiler version.** With identical source and config, a newer compiler enabling a few extra ABI options via `olddefconfig` is enough to cause logo offset and broken WiFi.
2. **Static compatibility checks cannot predict runtime behavior.** Even with matching vermagic, MODVERSIONS and symbol dependencies, the kernel can still misbehave due to changes in PAC/MTE/stack-protector/ftrace instrumentation.
3. **The user's observation of "the first boot logo is offset" was the most valuable clue**, redirecting the investigation from the WiFi module to the kernel ABI.
4. On Windows, the main trouble in building a Linux kernel is not the code but environment issues: CRLF, reserved filenames, symlinks and missing Unix tools.
5. The code that actually fixed slow charging was a single line; the remaining dozen-plus hours went into keeping the compiler from introducing features the factory build never had.
