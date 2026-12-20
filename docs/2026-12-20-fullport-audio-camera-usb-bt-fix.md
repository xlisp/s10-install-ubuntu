# Galaxy S10 (SM-G973N / beyond1lte) 全栈驱动适配与相机画质/对焦调优总结

> **日期**：2026-12-20
> **设备**：Samsung Galaxy S10 (SM-G973N / `beyond1lte`，Exynos 9820，8 GiB RAM / 128 GiB UFS)
> **系统基线**：Ubuntu 26.04 LTS + Phosh 0.54 + Linux `7.2.15-s10e-2`（基于 `pulpoff/linux-beyond0lte`）
> **U-Boot / DTB**：`build/flash/u-boot-fullport.img`（`build/uboot/u-boot` 分支 `exynos9820`，最新提交 `3dd9deb7`）
> **实测状态**：18 / 20 项硬件已打通；开机总耗时 **`6.076s`**（`969ms kernel + 5.106s userspace`）；`0` 个 failed 服务；可用内存 **`7436 MiB`**。

---

## 一、U-Boot 与设备树修复（`u-boot-fullport.img`）

相关提交位于 `build/uboot/u-boot`（分支 `exynos9820`：`185b35aa` → `7af42460` → `3dd9deb7`）：

1. **修复 U-Boot 启动循环崩溃（`185b35aa`）**：
   - **内核加载地址冲突**：`camera@99000000`（`no-map`）与原 `bootcmd` 加载地址 `0x99000000` 重叠导致加载即挂死。将 `exynos-mobile.env` 及 `CONFIG_SYS_LOAD_ADDR` 迁移至 **`0xa8000000` / `0xb0000000`**。
   - **分辨率被覆写**：移除 `exynos9820-beyond1lte.dts` 中重复的 S10e `1080x2280` `chosen` 节点，恢复 S10 原生 **`1440x3040`**。
   - **Wi-Fi PCIe 节点不匹配**：将主线 `pcie0` 切换为 `linux-beyond0lte` 对应的 `pcie_wifi` + `wlan_pwr`。
   - **重启误入 Recovery**：修正 `reboot-mode` 中 `mode-normal = <0x12345670>`（此前为 `0x12345674` 导致正常重启进入 Recovery）。
2. **回收内核保留内存 + 消除串口阻塞（`7af42460` / `3dd9deb7`）**：
   - `bootargs` 新增 `panic=30 reserved_mem_skip=sec_rdx_bootdev@880000000,secure_camera@96000000,camera_contig@98200000,camera@99000000 swiotlb=8192`，可用内存从 `6939 MiB` 增至 **`7436 MiB`**（回收 **+497 MiB**）。
   - 移除 `console=ttyGS0,115200n8`，彻底消除 USB 断开时的 `gs_close` 内核警告与开机 2 分 48 秒阻塞。
3. **新增相机与闪光灯设备树节点 + 扩容 DTB 栈偏移（`3dd9deb7`）**：
   - 新增 `s2mpb02` + `s2mpb02-flash`（`white:flash`）、`s2mpb03`、`csis0..2`、后主摄 `s5k2l4` + `ak7374@0c`（`hsi2c_3`）、后超广 `s5k3p9`、前置 `s5k3j1` + `ak7374@0c`（`hsi2c_21`）。
   - DTB 体积增至 68 KB 后触发 U-Boot 校验，将 `CONFIG_SYS_INIT_SP_BSS_OFFSET` 从 `0x80000` 提至 **`0x100000`**（1 MiB）。

---

## 二、Wi-Fi、蓝牙、USB / ADB 与启动死锁修复

### 1. Wi-Fi（BCM4375 B1 on PCIe）
- **问题**：`linux-beyond0lte` 的 `brcmfmac` 按 `brcmfmac4375b1-pcie.*` 请求固件，缺失触发 `brcmf_fw_crashed`。
- **修复**：在手机 `/lib/firmware/brcm/` 建立 `brcmfmac4375b1-pcie.{bin,txt,clm_blob}` → `brcmfmac4375-pcie.*` 软链。`wlp1s0` 2.4/5 GHz 自动连接稳定。

### 2. 蓝牙（BCM4375 B1 on UART + 耳机扫描）
- **问题**：BlueZ 5.85 的 `btmgmt` 在 `stdin=/dev/null`（systemd 非交互环境）下永久挂起，导致 `s10e-bt-addr` 超时失败，无法写入 EFS 真实 MAC 且射频异常。
- **修复**：
  - 手机 `/usr/local/sbin/s10e-bt-addr` 改用 `script -qec "btmgmt ..." /dev/null` PTY 包装并在 `power on` 前加 `sleep 1`。
  - `/etc/systemd/system/s10e-bt-addr.service` 改为 `Type=simple` + `RuntimeMaxSec=30`。
  - 实测 `hci0` 正常加载 `BCM4362A2.hcd` 并写入 EFS 真实 MAC **`A8:2B:B9:DF:31:25`**，BR/EDR + BLE 耳机搜索正常。

### 3. USB 三合一 Gadget、ADB 拔插 `offline` 与开机 2m48s 卡死
- **开机卡死根因**：`usb-gadget-setup.sh` 创建 `acm.usb0`（触发 `console=ttyGS0` 阻塞 PID 1）并在脚本内同步调用 `systemctl start adbd.service`，引发 95 秒 systemd 事务死锁。
- **拔插 `offline` 根因**：USB 断开重连时，AOSP `adbd` 在 `~UsbFfsConnection()` 等待 `FUNCTIONFS_UNBIND` 死锁，而 `g1/UDC` 仍保持绑定。
- **修复（手机端）**：
  - 拆分 `/usr/local/sbin/usb-gadget-prepare-adb.sh`；`/etc/systemd/system/adbd.service.d/s10.conf` 配置 `Before=usb-gadget.service`、`Type=simple`、`TimeoutStopSec=2`、`Restart=always`；移除 `usb-gadget-setup.sh` 内的 `systemctl` 调用并设置 `MaxPower=500`。
  - 部署 `s10e-usb-watch.service`（`/usr/local/sbin/s10e-usb-reconnect`）与 `s10-adb-watch.service`（`/usr/local/sbin/s10-adb-recover`，监听 `adbd` 日志中的 `UsbFfsConnection being destroyed` 并执行 UDC 解绑 → 重启 `adbd` → 重绑 UDC）。
- **关于插电脑充电说明**：普通电脑 USB 口仅提供 500 mA（2.5 W），亮屏运行时整机功耗常高于 2.5 W，表现为电量不涨或显示缓慢放电；接入支持 PD/BC1.2 的充电器可正常快充（`max77705-charger` 工作正常）。

---

## 三、音频（P4 Sound）与闪光灯（P5 Flash）

### 1. 音频全链路
- **问题**：未安装 `alsa-ucm-conf`，缺失 `/usr/share/alsa/ucm2/ucm.conf`，导致 PipeWire 回落到 `Dummy Output`。
- **修复（手机端）**：
  - 安装 `alsa-ucm-conf`、`alsa-utils`、`python3-evdev`。
  - 部署 `S10e` UCM2（`/usr/share/alsa/ucm2/conf.d/S10e/{S10e,HiFi}.conf`）、`/etc/wireplumber/wireplumber.conf.d/60-s10e-audio.conf`（强制 S32LE）、`/usr/local/sbin/exynos-callaudio`（用户修正为 `ubuntu`）、`/usr/local/bin/exynos-callaudiod`、`/usr/share/dbus-1/services/org.mobian_project.CallAudio.service`、`/usr/local/sbin/s10e-tone`。
  - 实测 PipeWire 暴露 `Built-in Audio Speaker` 与 `Built-in Audio Internal Microphones`，播放无报错。

### 2. 后置闪光灯 / 手电筒
- `s2mpb02-flash` 驱动正常注册 `/sys/class/leds/white:flash`（`max_brightness=12`），实测点亮/熄灭正常。

---

## 四、相机全栈部署与画质/曝光/对焦深度调优（P5 Cameras）

### 1. 硬件与设备拓扑（已验证）
| 摄像头 | 传感器 | I2C 总线/地址 | CSIS / Video | 对焦马达（VCM） | V4L2 Subdev | 备注 |
| --- | --- | --- | --- | --- | --- | --- |
| **后置主摄（广角）** | `S5K2L4` (`0x20c4`, rev `0xa102`) | `i2c-4 @ 0x10` | `csis0` / `video2` | `AK7374` (`i2c-5 @ 0x0c`, ID `0xf3=0x0e`) | `subdev0` / `subdev1` | 默认主摄（带 AF），当前启用 `2016×1134` / `1008×756` |
| **后置超广角** | `S5K3P9` (`0x3109`, rev `0xa101`) | `i2c-2 @ 0x2d` | `csis1` / `video3` | 无（物理定焦） | `subdev2` | `2304×1728` / `1152×864` |
| **前置相机** | `S5K3J1` (`0x30a1`, rev `0xa101`) | `i2c-3 @ 0x10` | `csis2` / `video4` | `AK7374` (`i2c-7 @ 0x0c`, ID `0xf3=0x0e`) | `subdev3` / `subdev4` | 带 AF，`3648×2736` / `1824×1368` |

> **RAW 数据实测确认**：Exynos 9820 CSIS WDMA 输出 **10-bit unpacked 小端**（每像素 2 字节，低 10 位有效，高 6 位全 0），原生 Bayer 排列确认是 **`GRBG`**，黑电平 **`64`**（16-bit 下 `4096`）。

### 2. 初版实拍问题诊断与 5 项根因修复

初版出图出现 **模糊、严重彩纹/红绿噪点、对焦不对**，通过抓拍原始帧、像素级分析、PipeWire 日志与 I2C 实测，精准定位并修复了以下 5 个问题：

1. **默认镜头错选定焦超广角**：
   - **原因**：`s5k2l4`（主摄 AF）与 `s5k3p9`（定焦超广）在 PipeWire 中同名 `Built-in Back Camera`，且前置 `s5k3j1` 优先级最高（800），导致桌面相机打开先用前置，切后摄又切到无对焦马达的超广角。
   - **修复**：部署 `/etc/wireplumber/wireplumber.conf.d/60-s10-cameras.conf`（备份见 [60-s10-cameras.conf](../patches/camera/60-s10-cameras.conf)），区分三摄名称并将 **`Rear Wide (AF)`** 优先级设为 `1000` 作为默认相机。
2. **主摄/超广角被锁在高速低曝光模式，触发 64× 极限增益**：
   - **原因**：`s5k2l4` 的 `2016×1134` 默认 240fps（最大曝光仅 **4.1 ms**），`s5k3p9` 的 `2304×1728` 默认 60fps（**16.6 ms**）；而 `simple.cpp` 未在 `swIsp_->configure()` 前拉高 `VBLANK`，导致室内直接顶满 `16× 模拟增益 × 4× 数字增益 = 64×`。
   - **修复**：在 `SimplePipelineHandler::configure()` 中，对默认帧率快于 30fps 的模式自动设置 30fps（`33333 us`）对应的 `VBLANK` 并调用 `device()->updateControlInfo()` 刷新曝光上限：
     - `s5k2l4`：`Exposure 16..5064`（4.1 ms）→ **`16..40877`（33.3 ms，进光量 ×8）**；
     - `s5k3p9`：`Exposure 7..1824`（16.6 ms）→ **`7..3658`（33.3 ms，进光量 ×2）**；
     - `agc.cpp` 中 `kMaxDigitalGain` 从 `4.0` 收敛至 **`2.0`**。
3. **`bayer_unpacked.frag` 存在纹素相位漂移、无降采样合并、无防拉链钳位（彩纹主因）**：
   - **原因**：上游 `libcamera-0.7.2-s10e.patch` 仅给 packed 格式的 `bayer_1x_packed.frag` 加了 `bin` 4×4 合并与精确纹素中心采样，而 Exynos 9820 走的是 unpacked 10-bit（`GL_RG`），实际执行的是未修补的 `bayer_unpacked.frag`！其 `Step` 误差和 `center.xy` / `center.zw` 舍入不一致导致周期性 Bayer 相位错位（彩纹），且 `3648×2736 -> 1080p` 丢弃了 75% 原始像素。
   - **修复**：重写 `bayer_unpacked.vert` 与 `bayer_unpacked.frag`，并将 `debayer_egl.cpp` 的 `bin` 阈值放宽至 `scale <= 0.65f`：
     - 严格使用整数像素中心 `(q + 0.5) / texels` 采样，彻底消除相位错位；
     - `scale <= 0.65f`（前置 `3648×2736 -> 1080p`）启用 **4 象限（4×4 原始像素）双线性加权合并**；
     - `scale > 0.65f`（主摄/超广角）使用精确纹素中心 McGuire 5×5 去马赛克 + **同色局部邻域防过冲钳位（Anti-zipper）**，消除高反差文字边缘的青/橙色边。
4. **原借用 CCM 矩阵增益过高放大彩噪**：
   - **原因**：原调校文件借用 `imx800` CCM（对角线 `2.0~2.84`，非对角线 `-1.35`），将室内色度噪点放大约 3 倍。
   - **修复**：替换为均衡自然的三星 S5K CCM（对角线 `1.36~1.60`，行和精确为 `1.0`），见 [patches/camera/](../patches/camera/)。
5. **自动对焦（AF）扫描过慢**：
   - **原因**：`af.cpp` 按 60fps 硬编码等待帧数（`startFrames=72`, `settle=12/17`），在 30fps 下单次扫焦长达 8–10 秒，用户按下快门时对焦尚未完成。
   - **修复**：改为按 30fps 校准（`kStartSeconds=0.5`, `kSettleSeconds=0.12`, `kSettleLongSeconds=0.18`），配合 `coarseStep: 40`，约 **1.5–2 秒**完成粗+精扫焦。

### 3. 修复前后量化实测（同一室内场景前置 1080p GPU SoftISP）
- 高频像素噪点 `hf_std`：`[27.92, 26.58, 26.71]` → **`[6.59, 5.75, 6.32]`**（**降低 4.3×**）
- 色度噪点 `chroma_RG / BG std`：`18.49 / 16.31` → **`9.53 / 7.20`**（**降低 2.2×**）
- 三摄帧率与曝光：主摄 `30.00 fps / 33.3 ms`、超广 `30.00 fps / 33.3 ms`、前置 `30.17 fps / 33.3 ms`；`AK7374` 在 `AfState=1` 主动扫焦。

### 4. 可复现补丁与配置文件归档
所有手机端 `libcamera` 修改与配置已完整导出至本仓库 `patches/camera/`：
- [libcamera-0.7.2-s10.patch](../patches/camera/libcamera-0.7.2-s10.patch)（基于 upstream `libcamera v0.7.2`，包含 `s10e` 基础补丁 + 本次 S10 全部画质/曝光/AF 修复）
- [s5k2l4.yaml](../patches/camera/s5k2l4.yaml)、[s5k3j1.yaml](../patches/camera/s5k3j1.yaml)、[s5k3p9.yaml](../patches/camera/s5k3p9.yaml)
- [60-s10-cameras.conf](../patches/camera/60-s10-cameras.conf)、[60-libcamera-softisp.conf](../patches/camera/60-libcamera-softisp.conf)、[s10e-camera.conf](../patches/camera/s10e-camera.conf)

---

## 五、S10 第 4 颗长焦摄像头实测硬件拓扑（原厂 DTBO）

从本机 SM-G973N 原厂 `/dev/sda13`（`dtbo`）反编译确认：
- **实际传感器**：**`S5K3M3`**（`fimc-is-3m3@2D`，`rev_reg = 0xa301`），并非早先推测的 `S5K3M5`；
- **I2C / 引脚 / 供电**：`hsi2c_19 @ 0x2d`、`gpio_reset = <&gpg3 0>`、`cam_mclk0`（与 `S5K2L4` 共用）、`s2mpb02` `ldo3/7/11/12`；后置双 AF 位于 `hsi2c_3`（主摄 `0x0c`，长焦 `0x0f`）；
- **MIPI 复用约束**：通过 **`gpio_subcam_sel = <&gpg4 3>`** 与前置 `S5K3J1` 共用同一个 **`csis2`** 通道（默认电平路由至前置 `S5K3J1`）。

---

## 六、后续优化路线图（按优先级与收益排序）

### A. 相机体验与画质进阶优化（低风险、纯用户态/小改动）
1. **成片 90° 方向旋转 / EXIF Orientation 修复**：
   - 现状：内核 `rot_back=270` / `rot_front=90` 已正确上报给 `libcamera`（`Property: Rotation = 270 / 90`），但 Ubuntu 26.04 自带的 `gnome-snapshot 50.0` 保存的 JPEG 仍为 `1920×1080` 横图且无 EXIF Orientation 标签。
   - 方向：检查 `libspa-libcamera.so` 的 `SPA_META_VideoTransform` 与 GStreamer `camerabin` / `videoflip method=automatic` 链路，或在 `debayer_egl.cpp` 的 `projMatrix` / `gnome-snapshot` 写入 EXIF Orientation / 旋转像素。
2. **PipeWire 帧率协商补丁（录像与高帧率支持）**：
   - 将 `/Users/xlisp/CppPro/linux-beyond0lte/mobian/camera/pipewire/framerate.patch` 合入 `libspa-0.2-libcamera`，使 `v4l2h264enc`（MFC 硬件编码录像）可正确协商帧率，并支持 30/60fps 动态切换。
3. **S10 专属 AF 曲线实测标定（`scanMin` & 对焦范围）**：
   - 用 `LIBCAMERA_AF_PROBE=1` 对准清晰近景（30 cm）与远景（>3 m），分别测出 `s5k2l4`（主摄）与 `s5k3j1`（前置）的真实 `AK7374` 死区 `scanMin` 与无穷远/微距码值，写入 `s5k2l4.yaml` / `s5k3j1.yaml`，可再将对焦耗时缩短约 30% 并提升弱光命中率。
4. **双光圈 F1.5 切换与色卡 CCM / EEPROM 校准**：
   - `s5k2l4` 的 F1.5 / F2.4 双光圈由 STM32 OIS MCU（`hsi2c_37 @ 0x51`）控制；若当前停留在 F2.4，切至 F1.5 可额外获得约 **+1.3 EV（2.5×）** 进光量（**注意**：严禁触发 MCU I2C bootloader 刷写引脚 `gpm29-0`）。
   - 为三摄 EEPROM（`hsi2c_3@0x50`、`hsi2c_1@0x51`、`hsi2c_21@0x51`）挂 `at24` 驱动，可读取原厂 AWB / LSC / AF pan-macro 标定数据。
5. **`S5K2L4` 12MP 全画幅模式（`4032×3024`）与 `S5K3J1` 暗光硬件 Binning（`1824×1368`）**：
   - `exynos9820-csis.c` 已具备 VC1 丢弃逻辑，后续可在安全验证后测试 `s5k3p9.full_modes=1` 解锁主摄 12MP 拍照；
   - 前置 `s5k3j1` 若开放 720p/1368p 优先使用 `1824×1368`（2×2 硬件合并），暗光信噪比还可再上一个台阶。
6. **可选：启用第 4 颗长焦 `S5K3M3`**：
   - 在 `s5k3p9.c` 补充 `S5K3M3` 寄存器初始化/模式表，并在 `csis2` 引入 `gpg4-3` 的 `video-mux` 切换（确保不影响已稳定的前置 `S5K3J1`）。

### B. 系统核心待办（P3 显示与休眠）
1. **Display（`decon-kms` DSC 支持）**：
   - S10 使用压缩面板 `S6E3FA7 (davinci1)`（`1440×3040` DSC），当前走 `simpledrm`。需在 `decon-kms` 驱动中补齐 Exynos 9820 DSC 配置，才能接管原生背光调节、息屏/亮屏与 PSR/AOD。
2. **Suspend（`s2idle` + `s10e-sleepd`）**：
   - 依赖 P3 显示接管关屏（当前 `sleep.target` 已 mask 防止黑屏死机）；打通 DECON 关屏后即可启用 `s2idle` 深度待机。

---

## 七、日常调试与安全速查

- **常用连接方式**：
  - Wi-Fi SSH：`ssh root@<手机IP>`（热点下通常为 `172.20.10.2`，家庭局域网曾为 `192.168.2.132`）
  - USB ADB：`adb shell`（设备名 `s10-linux`）
  - USB 串口：`/dev/cu.usbmodems10_linux*`（`ubuntu` / `ubuntu`）
- **刷写 U-Boot 铁律**：
  - 保留 `build/flash/boot-stock-backup.img` 及原厂 `system`/`vendor`/`product`/`radio` 分区不动；
  - 每次刷 `/dev/sda14` 前必须校验 `ANDROID!` 头、反编译 `u-boot.dtb` 核对关键节点、核对前后 SHA256；
  - 若从 Recovery（4.14 内核）挂载 Ubuntu 根分区 `/dev/block/sda31` 报 `orphan_present`，先执行 `e2fsck -fy` 与 `tune2fs -O ^orphan_file /dev/block/sda31`。
