# Samsung Galaxy S10 (SM-G973N 韩版) 原生 Ubuntu 26.04 LTS + Phosh 移动桌面

将韩版 Galaxy S10（Exynos 9820，`beyond1lte`，8 GB RAM / 128 GB UFS）刷成**原生 Ubuntu 26.04.1 LTS（resolute）+ Linux `7.2.15-s10e-2` + Phosh 0.54 原生移动桌面**（非 Ubuntu Touch / 非容器），同时**完整保留安卓 `system`/`vendor`/`product`/`radio` 分区**（可随时零损回退原厂 Android 12）。

> **当前硬件实测状态（2026-12-20，内核 `7.2.15-s10e-2`，开机 `6.5s`，`0` failed 服务，`0` 内核 Oops）：[20 / 20 驱动全面打通](driver_list.md) 🎉**
> - **显示（DECON0 Dual-DSC + S6E3HA9）**：自研 `panel-samsung-s6e3ha9-beyond1` 驱动 + 动态 DSC 接管，原生 `1440×3040 @ 60Hz` QHD+ AMOLED，支持 AOR 亮度调节、PSR 空闲零帧刷新、真实 `SLEEP_IN/SLEEP_OUT + 128B DSC PPS` 开关屏与 `DECON2 DP` 第二 CRTC
> - **GPU 3D 硬件加速**：Mali-G76 MP12（`panfrost 1.6.0` + Mesa 26.2.4，OpenGL ES 3.1，156–702 MHz DVFS），零拷贝 KMSRO 直出 Phosh 0.54 桌面
> - **深度休眠（s2idle）与全源唤醒**：`s10e-sleepd` 息屏 5 秒自动进入 `s2idle`（`freeze`），支持电源键、触控双击、充电器、来电/短信、RTC 闹钟与 Wi-Fi WoWLAN 单播唤醒（`IRQ 160 brcmf_host_wake`，实测自动休眠 152.9s 后 SSH 首包秒醒）
> - **Wi-Fi & 蓝牙**：BCM4375 B1 PCIe 2.4G/5G Wi-Fi（支持休眠保持关联与 WoWLAN 唤醒）+ UART 蓝牙（真实 EFS MAC，BR/EDR + BLE + PipeWire A2DP/HFP）
> - **4G 蜂窝 / 通话 / 短信**：Shannon S5000AP 基带 + `exynos-cpd` + ModemManager，LTE `rmnet0` 自动拨号（已修复移动场景 APN 被 `'internet'` 覆盖导致拒网/红色感叹号的 Bug），语音/短信/通话音频通路齐全
> - **音频（扬声器 / 听筒 / 麦克风）**：ABOX + CS47L93 编解码器 + 双 CS35L41 功放 + ALSA UCM2 + PipeWire S32LE + `exynos-callaudiod`
> - **三摄全栈 + 软 ISP 画质/对焦调优**：后广角主摄 `S5K2L4`（带 AK7374 自动对焦）+ 后超广角 `S5K3P9` + 前置 `S5K3J1`（带 AF）+ 后置闪光灯/手电筒 `white:flash`；自编 `libcamera v0.7.2` 软 ISP（已重写 Bayer Shader 消除彩纹并降噪 4.3×、拉齐 30fps 曝光、校准 AF）并补齐 `S2MPB02 BUCK1/BB1` 解决冷启动单镜头问题
> - **触控与传感器**：`s6sy761` 触控屏（冷/热重启稳定 + 双击唤醒）；`bcm4775_shub` 传感器中枢（加速度/光线/距离/指南针，`iio-sensor-proxy` 健康运行，已根治上游空指针 Oops）
> - **视频硬解 / DP / NFC / USB / 电池 / 内存 / 看门狗**：MFC H.264/HEVC/VP9 硬解、USB-C DisplayPort Alt Mode 驱动就绪、S3NRN82 NFC (`nfc0`)、USB 三合一 Gadget（NCM 网卡 + ACM 串口 + FunctionFS ADB `s10-linux`，拔插自愈且关机不卡顿）、MAX77705 充电/电量计/无线充、`reserved_mem_skip` 回收 +497 MiB 内存（可用 **7436 MiB**）、硬件看门狗 + `ramoops` pstore、S2MPS19 RTC、物理按键与震动马达
>
> 完整驱动状态明细见 **[driver_list.md](driver_list.md)**；详细技术文档见 **[docs/](docs/)**；一键备份与救砖还原见 **[docs/BACKUP-AND-RESTORE.md](docs/BACKUP-AND-RESTORE.md)**。

---

## 一、最终稳定架构（彻底告别嵌套 GPT / blkmap / systemd-boot）

```text
S-Boot（三星原厂不可替换，初始化 1440×3040 Dual-DSC 显示管线，经 U-Boot 链式引导）
  └─ boot 分区 (sda14, 55 MiB)：自编 U-Boot (`build/flash/u-boot-fullport.img`)
       ├─ 内置全栈 beyond1lte DTB（&decon S6E3HA9、Wi-Fi/BT、ABOX 音频、Shannon 4G、三摄+S2MPB02/03、NFC、闪光灯、DP）
       ├─ 大字体 64pt TrueType 控制台 + BOOTM_LEN=64M + SYS_INIT_SP_BSS_OFFSET=0x100000
       └─ 直读原生 UFS 分区 scsi 0:1c (cache = sda28) 加载到 0xa8000000 并用 booti 直接引导
            ├─ 首次安装态：存在 /initramfs-rescue.gz → 进救援安装器 → 格式化 sda31 安装 Ubuntu → 删掉安装器重启
            └─ 最终运行态：/vmlinuz (Linux 7.2.15-s10e-2) → root=/dev/sda31 + reserved_mem_skip + swiotlb=8192 → Ubuntu 26.04.1 LTS + Phosh 0.54
```

### UFS 分区布局（零改动主板 GPT，完整保留安卓固件分区）

| 分区 | 设备节点 | 大小 | 文件系统 / 用途 | 说明 |
|---|---|---|---|---|
| `boot` | `/dev/sda14` | 55 MiB | Android boot img (`u-boot-fullport.img`) | 原厂备份在 `build/flash/boot-stock-backup.img` |
| `recovery` | `/dev/sda15` | 64.5 MiB | LineageOS 19.1 Recovery | 提供 `fastbootd` 与 root `adb` 兜底救砖 |
| `cache` | `/dev/sda28` (`scsi 0:1c`) | 600 MiB | ext4 (`LABEL=ubuntu-boot`) → `/boot` | 存放 `/vmlinuz`（`7.2.15-s10e-2`），已在线扩满 |
| `userdata` | `/dev/sda31` | 111.5 GiB | ext4 (`LABEL=ubuntu-root`) → `/` | Ubuntu 26.04.1 LTS 根分区（可用 ~90 GiB） |
| `system` / `vendor` / `product` / `radio` | `sda25` / `sda26` / `sda27` / `sda16` | ~6.8 GiB | **原样未动** | `radio` 供 4G 基带直接加载；`vendor` 供提取三星固件 |
| `efs` / `sec_efs` / `dtbo` | `sda3` / `sda7` / `sda13` | ~48 MiB | **原样未动**（已备份） | 含原厂 IMEI / MAC / 基带校准与原厂 DTBO |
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
   - **实测结果**：`panfrost 1.6.0` 成功驱动 `mali-g76`（12 核，`shader_present=0x770077`），生成 `/dev/dri/renderD128` 与 `156–702 MHz` `devfreq`；`eglinfo -B` 报告 **`Mali-G76 MC12 (Panfrost)` / OpenGL 3.1 / OpenGL ES 3.1（Mesa 26.2.4）**。

---

### 突破 7：全栈内核升级（`7.2.15-s10e-2`）— 音频 / 蓝牙 / 4G 蜂窝 / 三摄软 ISP 调优 / USB 三合一 ADB / 闪光灯 / NFC / 内存回收

> 详细过程、相机画质实测数据与补丁见：[docs/2026-12-20-fullport-audio-camera-usb-bt-fix.md](docs/2026-12-20-fullport-audio-camera-usb-bt-fix.md)（补丁归档于 [patches/camera/](patches/camera/)）

1. **完整移植 `linux-beyond0lte` 外设驱动栈至 `beyond1lte`**：
   - 将内核加载地址移至 `0xa8000000`（避开 `camera@99000000` 保留内存），并提高 U-Boot `SYS_INIT_SP_BSS_OFFSET=0x100000` 以容纳 67 KB 全功能 DTB；启用 `reserved_mem_skip` 回收 497 MiB 厂商保留内存（可用内存提升至 **7436 MiB**）。
   - 一次打通 **ABOX + CS47L93 + 双 CS35L41 音频**（ALSA UCM2 + PipeWire S32LE + `exynos-callaudiod`）、**BCM4375 UART 蓝牙**（`BCM4362A2.hcd` + `s10e-bt-addr` 写入真实 EFS MAC）、**Shannon 4G 蜂窝**（`exynos9820-cp` + `exynos-cpd` + ModemManager）、**BCM4775 传感器中枢**、**MFC 视频硬解**、**S2MPB02 后置闪光灯**（`/sys/class/leds/white:flash`）、**S3NRN82 NFC**（`nfc0`）与 **DisplayPort Alt Mode**。
   - 搭建 **USB 三合一 Gadget**（NCM `usb0` + ACM 串口 + FunctionFS ADB `s10-linux`），部署 `s10-adb-watch` 与 `s10e-usb-watch` 彻底解决拔插 `offline`/掉线问题。
2. **三摄全栈出图 + `libcamera v0.7.2` 软 ISP 画质与对焦深度调优**：
   - 内核打通 `s2mpb02` / `s2mpb03`、`csis0..2` 与三颗镜头（后广角 `S5K2L4`+AF、后超广 `S5K3P9`、前置 `S5K3J1`+AF）；同时在 U-Boot DT 补齐 `S2MPB02_BUCK1`（1.3V）与 `S2MPB02_BB`（3.5V）常通供电，彻底修复冷启动/强重启后仅剩单镜头的问题。
   - 针对初始成片模糊、彩纹、暗光噪点大与对焦不准，对 `libcamera v0.7.2` 做了四项专项修复：重写 `bayer_unpacked.{vert,frag}`（精确纹素中心 + 4×4 四象限双线性合并降噪 **4.3×** + 邻域防拉链钳位）、配置阶段拉齐 30fps `VBLANK`（主摄曝光上限提升 **8×**）、换用均衡 S5K CCM 调校并校准 30fps AF 扫焦节拍（~1.5–2s 对焦完成），WirePlumber 默认首选 `Rear Wide (AF)`。

---

### 突破 8：P3 显示 Dual-DSC 接管（`S6E3HA9`）+ `s2idle` 自动深度休眠与 WoWLAN 唤醒

> 详细寄存器实测、补丁与验证日志见：[docs/2026-12-20-p3-display-dsc-s2idle-fix.md](docs/2026-12-20-p3-display-dsc-s2idle-fix.md)（补丁归档于 [patches/display-sleep/](patches/display-sleep/)）

1. **接管 S10 `S6E3HA9` 1440×3040 Dual-DSC 面板**：
   - 通过实机 DPU 只读探测确认 SM-G973N 实际为 Samsung `S6E3HA9 (beyond1 A3 S0)` 1440×3040 Dual-DSC 面板。改造 `exynos9820-decon-kms` 动态接管 S-Boot `dpath2=0x0b1` Dual-DSC 管线与 `SysMMU_DPUD0` IOVA 扫描，Phosh 切至**零拷贝 Panfrost KMSRO**（`card2-DSI-2`，`scale=4`）。
   - 自研 `panel-samsung-s6e3ha9-beyond1` 驱动，支持 AOR 亮度滑块（`/sys/class/backlight/19030000.display-controller.0`）、PSR 静止零帧刷新与真实 `DISPLAY_OFF+SLEEP_IN` ↔ `128B DSC PPS+SLEEP_OUT+DISPLAY_ON` 开关屏零报错恢复。
2. **启用 `s2idle` 深度休眠并根治三大真机稳定性 Bug**：
   - 修复上游 `bcm4775-shub` 未初始化 `SHUB_MAG` 等待队列导致的内核空指针 Oops（此前会把 `iio-sensor-proxy` 锁死在 `D` 状态从而阻塞 `s2idle` 冻结）。
   - 编译启用 `s10e-sleepd.service` + `brcmfmac` `host_wake=gpa0:7` WoWLAN：实测息屏 5 秒后自动进入 `s2idle`（`freeze`），支持电源键、触控双击、充电器、来电/短信、RTC 闹钟与 Wi-Fi 单播包秒级唤醒。
   - 修复 `exynos-cpd` 注册后未锁定附着 APN 导致移动场景短暂信号盲区被覆盖成 `'internet'` 引发 4G 拒网/红色感叹号的 Bug；给 `usb-gadget.service` 补 `ExecStop` 自动解绑 `g1/UDC` 根治关机 `adbd` 卡顿。

---

## 三、完整系统备份与灾难恢复（一键脚本）

> 完整操作指南与极端救砖流程见：[docs/BACKUP-AND-RESTORE.md](docs/BACKUP-AND-RESTORE.md)

项目内置了免手机临时空间、支持 SHA-256 强校验的流式备份与还原工具（默认备份到 gitignore 忽略的 `backups/` 目录，单次完整系统备份约 **959 MB**，耗时约 **1.5 分钟**）：

```bash
# 1. 全系统一键备份（U-Boot + Recovery + DTBO + EFS + /boot + Ubuntu 根文件系统）
./scripts/backup-s10.sh                     # 默认 USB ADB，system 模式（自动防休眠）
./scripts/backup-s10.sh --mode full         # 额外包含 /root/kernel 内核源码树
./scripts/backup-s10.sh --ssh root@<手机IP>  # 也支持通过 Wi-Fi SSH 备份

# 2. 灾难恢复：全盘一键无损还原（进 Recovery 模式，确认 adb devices 显示 recovery）
./scripts/restore-s10.sh backups/latest --all
adb reboot

# 3. 局部精准回退（不清空用户数据，仅恢复 U-Boot 或内核分区）
./scripts/restore-s10.sh backups/latest --only boot
./scripts/restore-s10.sh backups/latest --only kernel
```

---

## 四、日常使用、连接与运维速查

### 登录信息
- **账号密码**：`ubuntu` / `ubuntu`、`root` / `ubuntu`
- **Phosh 锁屏解锁**：上滑输入 `ubuntu`（数字键盘界面点左下角键盘图标切换字母键盘；也可在设置里改为纯数字密码）
- **Mac SSH 公钥**：已写入手机 `root` 与 `ubuntu` 的 `~/.ssh/authorized_keys`，支持免密登录

### 1. USB ADB 直连（推荐，随时免密进 root shell）
```bash
adb devices          # 正常显示 s10-linux    device
adb shell
```

### 2. Wi-Fi SSH 直连（支持从 s2idle 深度休眠远程单播唤醒）
```bash
ssh root@<手机局域网IP>    # 例如 ssh root@192.168.2.132（即使手机息屏休眠也能首包秒醒）
```

### 3. USB 串口直连（应急排查）
```bash
screen /dev/cu.usbmodems10_linux3 115200
# 退出 screen：Ctrl+A → K → Y
```

### 4. USB 网卡 + SSH + 共享 Mac 网络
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

### 5. 从保留的安卓分区提取固件 / 驱动
```bash
# 手机 Ubuntu 内直接只读挂载原厂 vendor 分区
sudo mkdir -p /mnt/android-vendor /mnt/android-system
sudo mount -o ro /dev/sda26 /mnt/android-vendor
ls /mnt/android-vendor/firmware   # 含 bcm4375 蓝牙/WiFi、AP_AUDIO_SLSI、NPU 等固件

# 如需查看 system 分区
sudo mount -o ro /dev/sda25 /mnt/android-system
```

### 6. 编译与更新 U-Boot（Mac 端）
```bash
cd ~/PyPro/s10-install-ubuntu/build/uboot/u-boot
export PATH="$HOME/tools/bash52/bin:/usr/local/opt/make/libexec/gnubin:/usr/local/bin:$PATH"
export OPENSSL3="$(brew --prefix openssl@3)"

# 增量编译 + 打包 Android boot 镜像
make O=../out CROSS_COMPILE=aarch64-linux-musl- \
  HOSTCFLAGS="-I$OPENSSL3/include" HOSTLDFLAGS="-L$OPENSSL3/lib" -j$(sysctl -n hw.ncpu) all
cd ~/PyPro/s10-install-ubuntu/build
python3 -I assets/mkbootimg_lite.py --kernel uboot/out/u-boot.bin --out flash/u-boot-fullport.img
```
刷入更新（强烈建议三校验：`ANDROID!` 头 + `dtc` 检查 + `dd` 读回 SHA256 比对）：可在 Ubuntu 内直接 `dd if=u-boot-fullport.img of=/dev/sda14 bs=4096 conv=fsync`，或在 Recovery `fastbootd` 下 `fastboot flash boot build/flash/u-boot-fullport.img`。

### 7. 进入 U-Boot 菜单 / Recovery / 回退安卓
- **进 U-Boot 菜单**：开机黑屏刚亮时**按住音量下键** → 可选 `6. Recovery` 进入 LineageOS Recovery（含 `fastbootd` 与 root `adb`）。
- **回退原厂安卓**：进 Download 模式执行：
  ```bash
  ./build/Heimdall/build/bin/heimdall flash --BOOT build/flash/boot-stock-backup.img
  ```
  随后在 Recovery 里双清 `userdata` 与 `cache` 即可回到原厂 Android 12（`system`/`vendor`/`product`/`radio` 一直未动）。

---

## 五、关键目录结构

```text
s10-install-ubuntu/
├── driver_list.md              20 / 20 硬件驱动适配总表
├── docs/
│   ├── BACKUP-AND-RESTORE.md                       完整系统备份与灾难恢复指南
│   ├── 2026-12-20-p3-display-dsc-s2idle-fix.md     P3 显示 Dual-DSC、s2idle 休眠与稳定性修复详录
│   ├── 2026-12-20-fullport-audio-camera-usb-bt-fix.md 音频/三摄软 ISP/蓝牙/USB/4G 全栈适配详录
│   └── 2026-12-20-wifi-touch-panfrost-fix.md       Wi-Fi/触控热重启/Panfrost GPU 修复记录
├── scripts/
│   ├── backup-s10.sh           全系统流式备份脚本（ADB/SSH、自动防休眠、SHA256 校验）
│   └── restore-s10.sh          裸机/局部一键还原脚本（强制 SHA256 校验、流式解压写入）
├── patches/
│   ├── fix-s6sy761-warm-reboot.patch   主线触摸屏热重启失灵修复补丁
│   ├── camera/                         libcamera v0.7.2 画质/对焦补丁、S5K 调校 YAML、WirePlumber 规则
│   └── display-sleep/                  DECON Dual-DSC 补丁、S6E3HA9 驱动、bcm4775 Oops 修复、4G APN 修复、s10e-sleepd 配置
├── backups/                    本机系统备份存放目录（已 gitignore）
└── build/
    ├── flash/
    │   ├── boot-stock-backup.img       原厂 boot 备份（回退安卓命根子，勿删！）
    │   ├── recovery.img                LineageOS 19.1 Recovery（提供 fastbootd + root adb）
    │   └── u-boot-fullport.img         全功能 U-Boot + beyond1lte DTB（刷入 /dev/sda14）
    ├── assets/                         打包脚本与 rootfs overlay
    ├── rescue/init                     主线内核救援安装器
    ├── Heimdall/build/bin/heimdall     本机编译的 Heimdall v1.4.2
    └── uboot/                          chiffathefox/u-boot (exynos9820) 源码与编译输出
```

---

## 六、常见坑速查表

| 症状 | 根因 | 解法 |
|---|---|---|
| U-Boot 报 `No partition table` / 嵌套分区找不到 | 旧方案 `userdata` 内嵌 GPT + 主线内核不扫嵌套分区 | 改用原生 UFS 分区 `cache` (`sda28`=`scsi 0:1c`) 做 `/boot`、`userdata` (`sda31`) 直接做 `/` |
| U-Boot 无法引导大内核或报 BSS/加载地址异常 | `BOOTM_LEN` 不足、`SYS_INIT_SP_BSS_OFFSET` 小于 68 KB DTB、或 `0x99000000` 撞上 `camera@99000000` 保留内存 | `BOOTM_LEN=0x4000000`、`SYS_INIT_SP_BSS_OFFSET=0x100000`、内核加载至 `0xa8000000` |
| Heimdall 刷大分区后出韩文绿色感叹号 | `EndSession` 未确认导致更新标志位残留且 `CACHE` 未提交 | 单刷 1 MB `heimdall flash --BOOT u-boot-fullport.img` 清标志；大分区一律走 Recovery `fastbootd` 或 `restore-s10.sh` |
| 主线内核 `Failed to execute /init (error -2)` 循环重启 | initramfs cpio 漏打 `bin` 目录项 | 用 `find . -mindepth 1` 完整打目录并建 `bin/sh -> busybox`，shebang 用 `#!/bin/sh` |
| 触摸屏无响应（热重启或改 DT 后） | ① U-Boot `ap2apm_mailbox` 缺 `"google,gs101-mbox"` 导致 PMIC `ldo19m`/`ldo27m` 未起；② 主线 `s6sy761` 无 `.shutdown` 且未断电复位 | ① `exynos9820.dtsi` 保留 `"google,gs101-mbox"`；② 内核打入 [fix-s6sy761-warm-reboot.patch](patches/fix-s6sy761-warm-reboot.patch) |
| 强重启（冷启动）后相机只剩 1 颗镜头 | 冷复位后 `S2MPB02` 硬件默认关闭总输入电源 `BUCK1` (1.3V) 与 `BB1` (3.5V) | 在 `exynos9820-beyond1lte.dts` 补全 `S2MPB02_BUCK1` 与 `S2MPB02_BB`（`regulator-always-on; regulator-boot-on;`） |
| 4G 移动场景长时间无信号且顶栏红感叹号 | `exynos-cpd` 注册成功后未锁定附着 APN，信号短暂中断超 30s 会下发 `'internet'` 覆盖 `'3gnet'` 引发拒网 | 打入 [exynos-cpd-lock-apn.patch](patches/display-sleep/exynos-cpd-lock-apn.patch) 注册后锁定有效 APN |
| `s2idle` 休眠卡 20s 失败（`iio-sensor-proxy` 卡 D 状态） | 上游 `bcm4775-shub` 中 `SHUB_MAG` 延迟注册前 `type==0==SENSOR_ACCEL` 且未初始化 `wait` 队列导致持锁 Oops | 打入 [bcm4775-shub-fix-null-waitq.patch](patches/display-sleep/bcm4775-shub-fix-null-waitq.patch) 预初始化所有槽位 |
| 关机/重启卡死在 `Stopping adbd.service` (`dwc3 ep4in`) | `usb-gadget.service` 关机时未先解绑 `g1/UDC` 就向 `adbd` 发 `SIGTERM` | 在 [usb-gadget.service](patches/display-sleep/usb-gadget.service) 增加 `ExecStop` 自动清空 `g1/UDC` |
| Phosh 桌面元素过小或黑屏卡顿 | 1440×3040 高分屏默认 `scale=1`；或未配好 `DSI-2` 输出 | [phoc.ini](patches/display-sleep/phoc.ini) 为 `DSI-1`/`DSI-2`/`Unknown-1` 设 `1440x3040` `scale = 4`，使用零拷贝 Panfrost KMSRO |
