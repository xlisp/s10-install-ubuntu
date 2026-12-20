# Samsung Galaxy S10 (SM-G973N 韩版) 原生 Ubuntu 26.04 LTS + Phosh 移动桌面

将韩版 Galaxy S10（Exynos 9820，`beyond1lte`，8 GB RAM / 128 GB UFS）刷成**原生 Ubuntu 26.04.1 LTS（resolute）+ 主线 Linux 7.2.0-rc2 + Phosh 0.54 原生移动桌面**（非 Ubuntu Touch / 非容器），同时**完整保留安卓 `system`/`vendor`/`product`/`radio` 分区**方便后续直接提取三星固件与驱动研究 WiFi/4G。

> **当前硬件实测状态（2026-12-20，主线内核 `7.2.0-rc2`）**：
> - ✅ **已跑通**：
>   - **显示与 GPU 3D 硬件加速**：1440×3040 屏幕显示（`simpledrm`）+ **Mali-G76 MC12 GPU 硬件加速（`panfrost 1.6.0` + Mesa 26.2.4，OpenGL 3.1 / OpenGL ES 3.1，100–702 MHz 12 档 `devfreq` 调频）** + Phosh 0.54 触屏移动桌面（`WLR_RENDERER=gles2`）+ Stevia 虚拟键盘
>   - **Wi-Fi（2.4G / 5G）**：BCM4375（PCIe Gen2 x1，`exynos9820-pcie` + `phy-exynos9820-pcie` + `brcmfmac` + 韩版 SM-G973N 原厂固件 + `wpasupplicant`），`wlp1s0` 可正常扫描、连接与开机自动重连
>   - **触摸屏（冷启动 + 热重启均稳定）**：`s6sy761`，已通过 [fix-s6sy761-warm-reboot.patch](patches/fix-s6sy761-warm-reboot.patch) 根治主线热重启失灵 bug
>   - **存储与基础外设**：UFS 内部存储（`/` 110 GiB + `/boot` 562 MiB）、7.3 GiB 内存、USB NCM 网卡 + SSH（`172.16.42.1`）、USB ACM 串口（`/dev/cu.usbmodems10_linux3`）、震动马达、物理按键、慢充/电池信息
> - ⏳ **后续研究项**（安卓 `vendor` / `radio` 固件已完整保留在 `/dev/sda26` / `/dev/sda16`）：蓝牙（BCM4375 UART HCI）、4G 蜂窝/通话/短信（Exynos 9820 集成三星闭源 Shannon CP + SIPC5 + ABOX 音频，主线尚无驱动）、摄像头、音频（ABOX + CS47L93）、suspend（已 mask 禁用）

---

## 一、最终稳定架构（彻底告别嵌套 GPT / blkmap / systemd-boot）

```text
S-Boot（三星原厂不可替换，不传 DTB → 必须经 U-Boot 链式引导）
  └─ boot 分区 (sda14, 55 MiB)：自编 U-Boot (chiffathefox/exynos9820 分支改造)
       ├─ 内置修改后的 beyond1lte DTB（含 USB peripheral 模式 + simple-framebuffer）
       ├─ 大字体 64pt TrueType 控制台 + BOOTM_LEN=64M + SUPPORT_RAW_INITRD=y
       └─ 直读原生 UFS 分区 scsi 0:1c (cache = sda28) 并用 booti 直接引导主线内核
            ├─ 首次安装态：存在 /initramfs-rescue.gz → 进救援安装器 → 格式化 sda31 安装 Ubuntu → 删掉安装器重启
            └─ 最终运行态：仅剩 /vmlinuz → booti root=/dev/sda31 → Ubuntu 26.04.1 LTS + Phosh 0.54
```

### UFS 分区布局（零改动主板 GPT，完整保留安卓固件分区）

| 分区 | 设备节点 | 大小 | 文件系统 / 用途 | 说明 |
|---|---|---|---|---|
| `boot` | `/dev/sda14` | 55 MiB | Android boot img (`u-boot.img`) | 原厂备份在 `build/flash/boot-stock-backup.img` |
| `recovery` | `/dev/sda15` | 64.5 MiB | LineageOS 19.1 Recovery | 提供 `fastbootd` 与 root `adb` 兜底 |
| `cache` | `/dev/sda28` (`scsi 0:1c`) | 600 MiB | ext4 (`LABEL=ubuntu-boot`) → `/boot` | 存放 `/vmlinuz`，已在线 `resize2fs` 扩满 |
| `userdata` | `/dev/sda31` | 111.5 GiB | ext4 (`LABEL=ubuntu-root`) → `/` | Ubuntu 26.04.1 LTS 根分区（可用 ~104 GiB） |
| `system` / `vendor` / `product` / `radio` | `sda25` / `sda26` / `sda27` / `sda16` | ~6.8 GiB | **原样未动** | 进 Ubuntu 可 `mount -o ro /dev/sda26 /mnt` 直接提取固件 |
| microSD 卡 | `/dev/mmcblk0` | 32 GiB | **原样未动** | 主线 DTS 未接 MMC 控制器，完全不受影响 |

---

## 二、核心突破实录：如何解决反复重启与 U-Boot / 启动链全套坑

前期尝试反复重启、卡死在 U-Boot 或内核 panic，逐层解剖源码后发现了 **5 个关键根因** 并全部彻底解决：

### 突破 1：废弃“userdata 内嵌 GPT + blkmap + systemd-boot”，改用原生 UFS 分区直启

旧方案试图在 `userdata`（`sda31`）内部再建一张嵌套 GPT，靠 U-Boot `blkmap` 映射并用 `bootefi bootmgr` 启动 `systemd-boot`，同时踩了 **4 个致命坑**：

1. **误诊 `blkmap ×8` 偏移**：旧尝试看到 `No partition table` 后误以为韩版 UFS 的 4K 扇区与 `blkmap` 的 512B 扇区差 8 倍。查看 U-Boot 源码 `drivers/block/blkmap.c:184` 可知 `blkmap_map_linear()` 会**自动继承源块设备的 `blksz = 4096`**，根本不存在 ×8 偏差；真正原因是 `userdata` 偏移 4096 处根本不是 `EFI PART`（实测是 `0800 0000 0900 0000`）。
2. **主线内核不会自动扫描分区内的嵌套 GPT（最致命）**：Linux 内核把 `/dev/sda31` 当作分区而非整盘，**不会自动创建 `/dev/sda31p1`、`/dev/sda31p2`**，也不认识嵌套 GPT 的 `PARTLABEL=ubuntu-root`（除非 initramfs 里带 `kpartx`/`dmsetup`）。
3. **U-Boot `CONFIG_SYS_BOOTM_LEN` 太小**：原 `configs/exynos9820_defconfig` 里 `CONFIG_SYS_BOOTM_LEN=0x2000000`（32 MiB），而 `vmlinuz` 的 ARM64 Image 头里 `image_size=0x2490000`（**36.56 MiB**），直接超限。改为 `CONFIG_SYS_BOOTM_LEN=0x4000000`（64 MiB）。
4. **U-Boot 缺原始 initramfs 支持 + 内存加载地址撞上 `reserved-memory`**：
   - 原 `.config` 未开启 `CONFIG_SUPPORT_RAW_INITRD=y`，导致 `booti 0x99000000 0xa0000000:${filesize} ${fdtcontroladdr}` 拒绝加载原始 gzip cpio。
   - 查看 `exynos9820-common.dtsi` 保留内存：`el2_code@87000000`、`mm_debug@91200000`、`secure_camera@96000000..98200000`。此前把 36 MiB 内核加载到 `0x84000000` 或 `0x90000000` 会直接踩穿保留内存！安全空闲区间在 `0x98200000 ~ 0xbd000000`，最终选定：
     - 内核加载地址：`0x99000000`（`0x99000000 ~ 0x9b500000`）
     - initramfs 加载地址：`0xa0000000`
     - FDT：直接使用 U-Boot 实时修补过 6 组 DRAM bank 的 `${fdtcontroladdr}`

**最终改造后的 U-Boot 启动脚本（`board/samsung/exynos-mobile/exynos-mobile.env`）**：
```sh
bootcmd=mw.l 0x19030070 0x1281 1;
	ufs init;
	scsi scan;
	setenv bootpart 1c;
	part number scsi 0 CACHE bootpart;
	echo "=== S10 Ubuntu Boot (scsi 0:${bootpart}) ===";
	if load scsi 0:${bootpart} 0x99000000 /vmlinuz; then
		echo "vmlinuz loaded (${filesize} bytes)";
		if load scsi 0:${bootpart} 0xa0000000 /initramfs-rescue.gz; then
			echo "=== RESCUE INSTALLER ===";
			setenv bootargs "console=tty0 loglevel=8 panic=30";
			booti 0x99000000 0xa0000000:${filesize} ${fdtcontroladdr};
		else
			echo "=== UBUNTU 26.04 LTS ===";
			setenv bootargs "root=/dev/sda31 rootfstype=ext4 rootwait rw console=tty0 console=ttyGS0,115200n8 fbcon=font:TER16x32 loglevel=4";
			booti 0x99000000 - ${fdtcontroladdr};
		fi;
	else
		echo "ERROR: failed to load /vmlinuz from scsi 0:${bootpart}";
		part list scsi 0;
		ls scsi 0:${bootpart} /;
	fi;
	pause;
	bootmenu
```
*(注：U-Boot 分区编号使用十六进制，`sda28` = `0x1c`；同时 `scsi scan` 时出现的若干 `exynos-ufshc: OCS error from controller = 7` 是扫描空 LUN 产生的无害日志，不影响 `scsi 0` 读写。)*

---

### 突破 2：Heimdall 刷大分区触发绿色感叹号 + U-Boot `Failed to load '/vmlinuz'` 死循环

- **现象 1（绿色感叹号 / Smart Switch 紧急恢复屏）**：
  用 `heimdall` 一次刷 `CACHE`（144 MiB）+ `BOOT`（1 MiB）时，虽然进度条走到 100%，但收尾报 `ERROR: Failed to receive session end confirmation!`，重启后三星 S-Boot 弹出韩文感叹号界面（Smart Switch 紧急恢复）。
  - **秒清技巧**：无需重刷整机！这个界面本质仍在 Download 模式，只需 `heimdall flash --BOOT build/flash/u-boot.img`（仅 1 MiB，0.5 秒正常完成 `EndSession + Reboot`）即可立刻清除标志位并正常重启。
  - **额外注意**：`heimdall print-pit --no-reboot` 结束会话后，三星 Download 模式不会接受第二次连接，需要重启重新进 Download 模式。
- **现象 2（U-Boot 反复循环 `Failed to load '/vmlinuz'`）**：
  U-Boot 日志里**没有**打印 `Can't set block device` 或 `Unrecognized filesystem type`，直接报 `Failed to load '/vmlinuz'`。对照 `fs/fs.c` 源码可知：`ext4fs_mount()` 已经成功，只是分区里没有 `/vmlinuz`——证明 `heimdall` 未完成 `EndSession` 时 `CACHE` 并未真正提交，里面仍是安卓原来的空 ext4 `/cache`！
- **根治方案**：
  1. 用 `heimdall` 只刷 65 MiB 的 LineageOS `recovery.img`（7 秒 100% 稳定），进 U-Boot 菜单选 **`6. Recovery`** → LineageOS Recovery 选 **`Advanced` → `Enter fastboot`**（进入 `fastbootd`）。
  2. 在 Mac 上用自带的 Android `mke2fs`（1.47.2）直接 `-d` 打包 `boot-cache.img`（144 MiB），且**必须关闭 U-Boot 不兼容的新 ext4 特性**：
     ```bash
     /usr/local/bin/mke2fs -F -t ext4 -b 4096 \
       -O ^64bit,^metadata_csum,^orphan_file,^metadata_csum_seed \
       -L ubuntu-boot -d /tmp/boot-cache-dir build/flash/boot-cache.img 144M
     ```
  3. 走 `fastbootd` 刷入：`fastboot flash cache build/flash/boot-cache.img && fastboot reboot`（**4.3 秒写完**，彻底告别 Heimdall 大文件问题）。

---

### 突破 3：主线内核 0.9s 启动但卡 `Failed to execute /init (error -2)` 反复重启

- **现象**：刷完 `cache` 后，主线 Linux `7.2.0-rc2` 成功引导，0.46s 认出全部 `sda1..sda31` 和触摸屏 `s6sy761`，但在 0.94s 报：
  `Run /init as init process` → `Failed to execute /init (error -2)` → Kernel panic 循环重启。
- **根因**：
  1. 打包 `initramfs-rescue.gz` 时只往 cpio 喂了 `init` 和 `bin/busybox`，**漏掉了 `bin` 目录本身**，内核解包 initramfs 时跳过 `bin/busybox`，导致 `/init` 头部 `#!/bin/busybox sh` 找不到解释器报 `-ENOENT`（`-2`）。
  2. 原方案把 Alpine 动态链接的 `mke2fs` 塞进 initramfs，但该 `mke2fs` 依赖 `libarchive.so.13` 等一串 `.so`，极易运行崩。
- **根治方案（`build/build-rescue.sh` + `build/rescue/init`）**：
  1. initramfs 仅放静态编译的 `bin/busybox` + 软链 `bin/sh -> busybox` + `init`（`#!/bin/sh`），用 `find . -mindepth 1 | sed 's|^\./||' | sort | cpio -o -H newc -R 0:0` 完整打包所有目录节点，总大小仅 693 KB。
  2. 救援安装器直接挂载 `/dev/sda28` 到 `/boot` 读取 `/boot/payload.tar.gz`，在 RAM 里解压 `ubuntu-base.tar.gz` 到 `/tmp/ub` 并 **chroot 调用 Ubuntu 自带的原生 glibc `/usr/sbin/mke2fs`** 格式化 `/dev/sda31`（`-L ubuntu-root`），随后解压 rootfs、装完 147 个 deb、配置账号与服务、删除 `/boot/initramfs-rescue.gz` 与 `/boot/payload.tar.gz` 后自动重启——**一次跑通进入 `Ubuntu 26.04.1 LTS s10-ubuntu tty1`！**

---

### 突破 4：成功进 Ubuntu 登录终端，但 USB 网卡/串口不出现、SSH 失败、屏幕字体极小

进入 `s10-ubuntu login:` 后，逐一排查解决了 4 个收尾问题：

1. **USB 网卡/串口无设备（设备树缺 `dr_mode`）**：
   `exynos9820-common.dtsi` 里的 `&usbdrd_dwc3` 没写 `dr_mode`，主线内核 `CONFIG_USB_DWC3_DUAL_ROLE=y` 默认落到 OTG/Host 模式，导致 `/sys/class/udc` 为空。
   - **修复**：在 `build/uboot/u-boot/dts/upstream/src/arm64/exynos/exynos9820-common.dtsi` 添加：
     ```dts
     &usbdrd_dwc3 {
     	dr_mode = "peripheral";
     	maximum-speed = "high-speed";
     	snps,dis_u2_susphy_quirk;
     	snps,dis_u3_susphy_quirk;
     };
     ```
     增量重编 `u-boot.img` 并 `fastboot flash boot`（0.12 秒）即可生效，无需重装 Ubuntu。
2. **`usb-gadget-setup.sh` 权限、属主与 configfs 路径错误**：
   - 从 macOS overlay 复制的 `usb-gadget-setup.sh` 和 `firstboot.sh` 缺少 `+x` 权限，且 `/`、`/etc` 属主变成 `501:20`（导致 `systemd-tmpfiles` 和 `polkitd` 报 `unsafe path transition`）。
   - 原脚本第 20 行写了 `echo 0x0080 > "$GADGET/bmAttributes"`（configfs 根目录无此文件，应在 `configs/c.1/bmAttributes`），`set -e` 直接退出；同时应设 `bcdUSB = 0x0200`。
   - 脚本自动找非 `lo` 网卡时误把 `172.16.42.1/24` 配给了排在 `usb0` 前面的 `ip6_vti0`，需显式指定 `usb0`（并在 `10-usb0.network` 里用 `MACAddress=9a:44:f2:10:20:31` 匹配）。
   - **修复**：进 LineageOS Recovery → `Advanced → Enable ADB`，直接 `mount /dev/block/by-name/userdata /mnt/ub` 修复权限、属主与脚本后重启，拔插一次 USB 线，Mac 侧立刻识别出 `Samsung S10 (Ubuntu)`（`en6`）与串口 `/dev/cu.usbmodems10_linux3`！
3. **SSH 服务启动失败**：
   离线 `dpkg` 安装未触发 `ucf` 生成 `/etc/ssh/sshd_config`，且首次运行 `sshd -t` 缺少 `/run/sshd`。补齐 `/etc/ssh/sshd_config`（开启 `PasswordAuthentication yes`、`PermitRootLogin yes`）并 `mkdir -p /run/sshd` 后，`ssh.service` 与 `ssh.socket` 立即监听 `22` 端口。
4. **TTY1 终端字体太小**：
   内核参数 `fbcon=font:TER16x32` 会被 Ubuntu 自带的 `console-setup.service` 覆盖回 `8x16`。移除 `console-setup.service` 自启，新增 `s10-console-font.service` 在开机时设置 `Uni2-DejaVuBold59x32.psf.gz`，并顺手 `resize2fs /dev/sda28` 把 `/boot` 在线扩容到完整的 562 MiB。

---

### 突破 5：免 Mac `sudo` 联网安装 Phosh 0.54 移动桌面

- **免 `sudo` 联网技巧**：macOS 插入 USB NCM 网卡（`en6`）后会自动分配链路本地 IP（如 `169.254.112.100/16`）。通过串口给手机 `usb0` 加上同网段 IP `169.254.112.101/16`，在 Mac 用户态起一个临时 Python HTTP 代理监听 `169.254.112.100:18080`，同步手机 UTC 时间（避免 `apt` 证书/Release 日期校验失败），再配置 `/etc/apt/apt.conf.d/99-usb-proxy` 即可全速 `apt update && apt install`（装完后清理代理配置）。
- **已安装的桌面组件**：
  ```bash
  apt-get -f install -y
  apt-get install -y --no-install-recommends \
    phosh-core phosh-mobile-settings phosh-mobile-tweaks \
    gnome-console nautilus gnome-text-editor \
    fonts-noto-core fonts-noto-cjk \
    mesa-libgallium libgl1-mesa-dri libgles2 xwayland \
    libinput-tools curl ca-certificates
  ```
- **S10 `simpledrm` + 1440×3040 高分屏关键配置**：
  1. 加入设备组：`usermod -aG video,input,render,tty ubuntu`
  2. `/etc/phosh/phoc.ini`（`scale = 4` 等效 `360×760` 标准手机逻辑分辨率）：
     ```ini
     [core]
     xwayland=true

     [output:Unknown-1]
     mode = 1440x3040
     scale = 4
     ```
3. `/etc/systemd/system/phosh.service.d/s10.conf`（已升级为 Mali-G76 Panfrost 硬件加速，通过 `/dev/dri/renderD128` 渲染并输出到 `simpledrm` `/dev/dri/card0`）：
     ```ini
     [Service]
     Environment=WLR_RENDERER=gles2
     Environment=WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128
     Environment=WLR_NO_HARDWARE_CURSORS=1
     Environment=MOZ_ENABLE_WAYLAND=1
     ```
     *(若需临时回退 CPU 软渲染，可还原 `/etc/systemd/system/phosh.service.d/s10.conf.sw-backup`，使用 `WLR_RENDERER=pixman` + `LIBGL_ALWAYS_SOFTWARE=1` + `GSK_RENDERER=cairo`。)*
  4. 启用开机自启：`systemctl set-default graphical.target && systemctl enable --now phosh.service`

---

### 突破 6：打通 Wi-Fi（BCM4375）、根治 `s6sy761` 热重启触摸失灵、开启 Mali-G76 GPU 硬件加速（Panfrost）

> 完整代码 diff、内核配置变更与每一步复现命令见：[docs/2026-12-20-wifi-touch-panfrost-fix.md](docs/2026-12-20-wifi-touch-panfrost-fix.md)

2026-12-20 一次性打通了三大关键体验项：

1. **Wi-Fi（BCM4375 over PCIe Gen2 x1）**：
   - **U-Boot DT**：在 `exynos9820.dtsi` / `exynos9820-common.dtsi` / `exynos9820-pinctrl.dtsi` 加入 `pcie0`、`pcie0_phy`、`wlanen_regulator`（`gpg0-5`）与 `pcie0_clkreq`（`gpf2-0`），同时保留 `&usbdrd_dwc3` 的 `dr_mode = "peripheral"`。
   - **关键踩坑（`ap2apm_mailbox` 兼容性回归）**：同步上游 U-Boot DT 时 `ap2apm_mailbox` 的 `compatible` 被改成 `"samsung,exynos9820-mbox", "samsung,exynos850-mbox"`，但 `7.2.0-rc2`（commit `3030da6`）的 `drivers/mailbox/exynos-mailbox.c` 只匹配 `"google,gs101-mbox"`！导致 `acpm_ipc` → `s2mps19-pmic` → 触摸供电 `ldo19m`/`ldo27m` 全挂（触摸彻底失灵）。在 `exynos9820.dtsi` 补回 `"google,gs101-mbox"` 后立即恢复。
   - **内核与固件**：原生编译启用 `CONFIG_PCIE_EXYNOS9820=y`、`CONFIG_PHY_EXYNOS9820_PCIE=y`、`CONFIG_PCI_PWRCTRL_GENERIC=y`、`CONFIG_BRCMFMAC=m`、`CONFIG_BRCMFMAC_PCIE=y`；从 `/dev/sda26` 提取韩版 `SM-G973N` 的 `brcmfmac4375-pcie.{bin,txt,clm_blob}` 放入 `/lib/firmware/brcm/`；安装 `wpasupplicant wireless-regdb iw rfkill` 后 `wlp1s0` 立即支持 2.4G/5G 扫描与连接（`1170 Mbit/s`），并可直接通过局域网 Wi-Fi SSH 登录手机。
2. **根治主线 `s6sy761` 触摸屏热重启失灵 bug（[patches/fix-s6sy761-warm-reboot.patch](patches/fix-s6sy761-warm-reboot.patch)）**：
   - **根因**：主线 `drivers/input/touchscreen/s6sy761.c` 缺少 `.shutdown` 回调，热重启时 `s2mps19-pmic` 的 `ldo19m`/`ldo27m` 供电不断电；新内核启动时 `s6sy761_power_on()` 仅执行 `regulator_bulk_enable()` 并硬等 `S6SY761_INFO_BOOT_COMPLETE` 事件，未断电的芯片不会重发该事件，导致驱动直接返回 `-ENODEV`。
   - **修复**：新增 `s6sy761_shutdown()` 在重启/关机前关闭感应并断电；同时在 `s6sy761_power_on()` 未收到 `BOOT_COMPLETE` 时主动执行 `regulator_bulk_disable()` → 延时 100ms → `regulator_bulk_enable()` 硬断电复位并轮询等待启动完成，随后切回 Normal 模式并清事件栈。连续多次热重启实测 100% 正常响应。
3. **开启 Mali-G76 MC12 GPU 3D 硬件加速（Panfrost）**：
   - **内核**：启用 `CONFIG_DRM_PANFROST=m`（自动选入 `DRM_SCHED=m`、`IOMMU_IO_PGTABLE_LPAE=y`）与 `CONFIG_DEVFREQ_THERMAL=y`，写入 `/etc/modules-load.d/panfrost.conf` 实现开机自动加载。
   - **实测结果**：`panfrost 1.6.0` 成功驱动 `mali-g76`（12 核，`shader_present=0x770077`），生成 `/dev/dri/renderD128` 与 `100–702 MHz` 12 档 `devfreq`；`eglinfo -B` 报告 **`Mali-G76 MC12 (Panfrost)` / OpenGL 3.1 / OpenGL ES 3.1（Mesa 26.2.4）**；`phoc` 通过 `/dev/dri/renderD128` 硬件合成并输出到 `simpledrm`。

---

## 三、日常使用、连接与运维速查

### 登录信息
- **账号密码**：`ubuntu` / `ubuntu`、`root` / `ubuntu`
- **Phosh 锁屏解锁**：上滑输入 `ubuntu`（数字键盘界面点左下角键盘图标切换字母键盘；也可在设置里改为纯数字密码）
- **Mac SSH 公钥**：已写入手机 `root` 与 `ubuntu` 的 `~/.ssh/authorized_keys`，支持免密登录

### 1. USB 串口直连（无需配 IP，随时可用）
```bash
screen /dev/cu.usbmodems10_linux3 115200
# 退出 screen：Ctrl+A → K → Y
```

### 2. USB 网卡 + SSH + 共享 Mac 网络
```bash
# 查看 S10 对应的网卡号（通常为 en6）
networksetup -listallhardwareports | grep -A1 "Samsung S10"

# 配置 Mac 端 IP 并 SSH
sudo ifconfig en6 172.16.42.2/24 up
ssh ubuntu@172.16.42.1

# 开启 NAT 共享网络给手机（供 apt / 上网使用）
sudo sysctl -w net.inet.ip.forwarding=1
echo "nat on en0 from 172.16.42.0/24 to any -> (en0)" | sudo pfctl -f -
sudo pfctl -e
```
*(若重启手机后 Mac 侧未立刻枚举出 USB 网卡，热拔插一次 USB 线即可。)*

### 3. 从保留的安卓分区提取固件 / 驱动（后续折腾 WiFi / 4G / 音频）
```bash
# 手机 Ubuntu 内直接只读挂载原厂 vendor 分区
sudo mkdir -p /mnt/android-vendor /mnt/android-system
sudo mount -o ro /dev/sda26 /mnt/android-vendor
ls /mnt/android-vendor/firmware   # 含 bcm4375 蓝牙/WiFi、AP_AUDIO_SLSI、NPU 等固件

# 如需查看 system 分区
sudo mount -o ro /dev/sda25 /mnt/android-system
```

### 4. 编译与更新 U-Boot（Mac 端）
```bash
cd ~/PyPro/s10-install-ubuntu/build/uboot/u-boot
export PATH="$HOME/tools/bash52/bin:/usr/local/opt/make/bin:$PATH"
export OPENSSL3="$(brew --prefix openssl@3)"

# 首次或改 defconfig 时需要重跑 defconfig 并禁用 mkeficapsule：
# gmake O=../out CROSS_COMPILE=aarch64-linux-musl- HOSTCFLAGS="-I$OPENSSL3/include" HOSTLDFLAGS="-L$OPENSSL3/lib" exynos9820_defconfig
# sed -i '' 's/^CONFIG_TOOLS_MKEFICAPSULE=.*/# CONFIG_TOOLS_MKEFICAPSULE is not set/' ../out/.config

# 增量编译 + 打包 Android boot 镜像
gmake O=../out CROSS_COMPILE=aarch64-linux-musl- HOSTCFLAGS="-I$OPENSSL3/include" HOSTLDFLAGS="-L$OPENSSL3/lib" -j8
cd ~/PyPro/s10-install-ubuntu/build
python3 -I assets/mkbootimg_lite.py --kernel uboot/out/u-boot.bin --out flash/u-boot.img
```
刷入更新：`fastboot flash boot build/flash/u-boot.img`（在 LineageOS Recovery `fastbootd` 下）或 `heimdall flash --BOOT build/flash/u-boot.img`（Download 模式）。

### 5. 进入 U-Boot 菜单 / Recovery / 回退安卓
- **进 U-Boot 菜单**：开机黑屏刚亮时**按住音量下键** → 可选 `6. Recovery` 进入 LineageOS Recovery（含 `fastbootd` 与 root `adb`）。
- **回退原厂安卓**：进 Download 模式执行：
  ```bash
  ./build/Heimdall/build/bin/heimdall flash --BOOT build/flash/boot-stock-backup.img
  ```
  随后在 Recovery 里双清 `userdata` 与 `cache` 即可回到原厂 Android 12（`system`/`vendor`/`product`/`radio` 一直未动）。

---

## 四、关键目录结构

```text
build/
├── flash/
│   ├── boot-stock-backup.img   原厂 boot 备份（回退安卓命根子，勿删！）
│   ├── recovery.img            LineageOS 19.1 Recovery（提供 fastbootd + root adb）
│   ├── u-boot.img              自编 U-Boot（大字体 + 64M BOOTM + raw initrd + USB peripheral DTB）
│   ├── boot-cache.img          144 MiB ext4 /boot 镜像（刷入 cache 分区 sda28）
│   ├── initramfs-rescue.gz     精简 busybox-static 救援 initramfs（693 KB）
│   ├── staging-payload.tar.gz  安装载荷（ubuntu-base + 147 debs + 7.2 modules + overlay）
│   ├── ubuntu-base.tar.gz      Ubuntu 26.04.1 LTS arm64 base rootfs
│   └── debs/                   147 个离线基础 deb 闭包
├── assets/
│   ├── vmlinuz                 Nura/pmOS 主线内核 7.2.0-rc2 (35.1 MiB ARM64 Image)
│   ├── rootfs/                 rootfs overlay（usb-gadget、networkd、sshd、fstab、TUNA 源）
│   └── mkbootimg_lite.py       Android boot v0 打包器
├── rescue/init                 主线内核救援安装器（直读 sda28、格式化 sda31、安装配置并自清理）
├── build-rescue.sh             构建 initramfs-rescue.gz + staging-payload.tar.gz
├── Heimdall/build/bin/heimdall 本机编译的 Heimdall v1.4.2
└── uboot/                      chiffathefox/u-boot (exynos9820) 源码与编译输出
```

---

## 五、常见坑速查表

| 症状 | 根因 | 解法 |
|---|---|---|
| U-Boot 报 `No partition table` / 嵌套分区找不到 | 旧方案 `userdata` 内嵌 GPT + 主线内核不扫嵌套分区 | 改用原生 UFS 分区 `cache` (`sda28`=`scsi 0:1c`) 做 `/boot`、`userdata` (`sda31`) 直接做 `/` |
| U-Boot 无法引导 35 MiB 内核或 raw initramfs | `CONFIG_SYS_BOOTM_LEN=32M` 不足、未开 `SUPPORT_RAW_INITRD`、加载地址撞上 `reserved-memory` | `BOOTM_LEN=0x4000000` + `SUPPORT_RAW_INITRD=y` + 加载至 `0x99000000`/`0xa0000000` |
| Heimdall 刷大分区后出韩文绿色感叹号 | `EndSession` 未确认导致更新标志位残留且 `CACHE` 未提交 | 单刷 1 MB `heimdall flash --BOOT u-boot.img` 清标志；大分区一律走 LineageOS Recovery `fastbootd` |
| 主线内核 `Failed to execute /init (error -2)` 循环重启 | initramfs cpio 漏打 `bin` 目录项 | 用 `find . -mindepth 1` 完整打目录并建 `bin/sh -> busybox`，shebang 用 `#!/bin/sh` |
| 进 Ubuntu 后 Mac 识别不到 USB 网卡/串口 | DTS 缺 `dr_mode = "peripheral"`；或脚本缺 `+x` / `bmAttributes` 路径错 / 需热拔插 | 补全 DTS `dr_mode`、修正 `usb-gadget-setup.sh` 权限与路径；开机后热拔插一次 USB 线 |
| `ssh.service` 启动失败 | 离线装 `openssh-server` 未生成 `/etc/ssh/sshd_config` 与 `/run/sshd` | 手动写入 `/etc/ssh/sshd_config` 并 `mkdir -p /run/sshd` |
| 触摸屏无响应（热重启或改 DT 后） | ① U-Boot `ap2apm_mailbox` 缺 `"google,gs101-mbox"` 导致 PMIC `ldo19m`/`ldo27m` 未起；② 主线 `s6sy761` 无 `.shutdown` 且未断电复位 | ① `exynos9820.dtsi` 保留 `"google,gs101-mbox"`；② 内核打入 [fix-s6sy761-warm-reboot.patch](patches/fix-s6sy761-warm-reboot.patch) 后热重启已彻底根治 |
| Wi-Fi `wlp1s0` 在 NetworkManager 显示 `unavailable` | 最小化 Ubuntu rootfs 未安装 `wpasupplicant` | `apt-get install -y wpasupplicant wireless-regdb iw rfkill` 并重启 `NetworkManager` |
| Phosh 桌面元素过小或黑屏卡顿 | 1440×3040 高分屏默认 scale=1；或未开 Panfrost GPU 加速 | `phoc.ini` 设 `scale = 4`；内核启用 `CONFIG_DRM_PANFROST=m`，`s10.conf` 设 `WLR_RENDERER=gles2` + `WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128` |
