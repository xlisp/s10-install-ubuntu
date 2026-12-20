# Samsung Galaxy S10 (SM-G973N / beyond1lte) 驱动适配总表

> **当前运行内核**：`7.2.15-s10e-2`（基于 `/Users/xlisp/CppPro/linux-beyond0lte` + [fix-s6sy761-warm-reboot.patch](patches/fix-s6sy761-warm-reboot.patch)）
> **U-Boot / DT**：`build/flash/u-boot-fullport.img`（`exynos9820-beyond1lte.dtb`，加载地址 `0xa8000000`，`reserved_mem_skip` + `swiotlb=8192`）
> **开机耗时实测**：`969ms (kernel) + 5.106s (userspace) = 6.076s`（`0` 个 failed 服务）
> **对比基线**：`pulpoff/linux-beyond0lte` (Galaxy S10e)

## What works（S10 实测状态总表：18 / 20 已全面打通）

| Part | Upstream (S10e) Reference | S10 当前状态 | 实测详情 / 待办 |
| --- | --- | --- | --- |
| **Display** | 1080x2280 AMOLED (S6E3FA7) on DECON, brightness `s10e_panel_bl`, mDNIe, PSR, AOD | ⚠️ `simpledrm` 可用 | `1440x3040` 显示正常（Phosh `scale=4`），尚无背光调节/PSR/AOD；S10 为 DSC 压缩面板（`S6E3FA7 davinci1`），需给 `decon-kms` 自研 DSC 支持 |
| **GPU** | Mali-G76 MP12 with panfrost, OpenGL ES 3.1, DVFS 156–702 MHz | ✅ 已修复 | `panfrost 1.6.0` + Mesa 26.2.4，`/dev/dri/renderD128` 硬件合成，156–702 MHz DVFS |
| **Touchscreen** | S6SY761, double tap to wake | ✅ 已修复 | `s6sy761` + `s6sy761 gestures`（`event1`/`event2`），已打热重启修复补丁，冷/热重启稳定 |
| **Wi-Fi** | BCM4375 B1 on PCIe, 2.4 and 5 GHz | ✅ 已修复 | `exynos9820-pcie` (`pcie_wifi`) + `brcmfmac` + `brcmfmac4375b1-pcie.*` 固件软链，`wlp1s0` 2.4/5G 自动连接稳定 |
| **Bluetooth** | BCM4375 B1 on UART, Bluetooth LE included | ✅ 已修复 | `hci0`（`BCM4362A2.hcd` 补丁 + `s10e-bt-addr` PTY 模式写入 EFS 真实 MAC `A8:2B:B9:DF:31:25`），BR/EDR + BLE 扫描正常，PipeWire A2DP/HFP 已装 |
| **Sound** | CS47L93 codec + CS35L41 amps + ABOX (media + voice call) | ✅ 已修复 | 声卡 `0 [S10e]`（ABOX + CS47L93 + 双 CS35L41）+ `alsa-ucm-conf` + UCM2 + WirePlumber S32LE + `exynos-callaudio`/`exynos-callaudiod`；PipeWire 已出 `Built-in Audio Speaker` 与 `Internal Microphones` 且播放无报错 |
| **Modem** | Shannon CP from `radio` partition, voice/SMS/LTE (`rmnet0`) | ✅ 已修复 | `exynos9820-cp` + `exynos-cpd` + ModemManager，LTE `rmnet0` 自动拨号拿 IP，短信/数据/通话音频通路齐全 |
| **Sensors** | accelerometer, ambient light, proximity, compass via BCM4775 | ✅ 已修复 | `bcm4775_shub` 固件 `545126` 运行中，`iio:device0..2`（accel/light/prox）+ `iio-sensor-proxy` `active` |
| **Cameras** | rear wide S5K2L4 + AK7375 AF, ultra-wide S5K3P9, front S5K3J1 | ✅ 三摄全栈出图（画质/曝光/对焦已调优） | 内核 `s2mpb02`+`s2mpb03`、`csis0..2`、后广角 `S5K2L4`+AF、后超广 `S5K3P9`、前置 `S5K3J1`+AF 全通；已编译安装 `libcamera v0.7.2` + `libcamera-0.7.2-s10e.patch` + **S10 专项画质/对焦修复**：① 重写 `bayer_unpacked.frag`/`.vert`（精确纹素中心采样消除 Bayer 相位彩纹 + 降采样 4×4 四象限双线性合并降噪 4.3× + 同色邻域防拉链钳位）；② `simple.cpp` 配置阶段默认拉齐 30fps `VBLANK`（后主摄曝光上限 4.1ms→33.3ms 提升 8×，超广角 16.6ms→33.3ms 提升 2×），收敛数字增益上限至 2×；③ 替换温和均衡 S5K CCM 调校文件；④ 校准 30fps AF 扫描节拍（~1.5–2s 对焦完成）；⑤ WirePlumber 区分三摄名称并将 `Rear Wide (AF)` 设为默认主摄（见下方第 4 颗长焦硬件调研） |
| **Video** | MFC hardware decode: H.264, HEVC, VP9 | ✅ 已修复 | `s5p-mfc` 已注册 `/dev/video0`（`s5p-mfc-dec`）与 `/dev/video1`（`s5p-mfc-enc`） |
| **DisplayPort** | USB-C DP alt mode to HDMI docks (1080p60/120 + audio + CEC) | ✅ 驱动就绪（未插扩展坞实测） | `exynos9820-dp 130b0000.displayport`（`version 01040002`）已正常 probe |
| **USB** | device mode, host mode, USB 3 SuperSpeed, MAX77705 Type-C orientation | ✅ 已修复 | `dwc3` + MAX77705 Type-C（`port0`），三合一 gadget（NCM `usb0` + ACM 串口 + FunctionFS ADB `s10-linux`），已部署 `s10-adb-watch` 与 `s10e-usb-watch` 根治拔插 `offline`/掉线，且移除了 `console=ttyGS0`（`gs_close` 警告归零） |
| **Battery** | MAX77705 charger & fuel gauge, Qi wireless, Type-C/BC1.2/PD | ✅ 已修复 | `max170xx_battery` + `max77705-charger` + `max77705-usbc` 均正常（普通 500 mA 电脑 USB 口受限于 2.5 W 输入，需接 PD 充净充） |
| **Suspend** | s2idle (`s10e-sleepd`), ~200 mA asleep, wake on call/SMS/Wi-Fi/keys/tap/charger | ❌ 待修复 | 依赖 DECON 面板驱动接管关屏（`sleep.target` 目前已 mask 防止黑屏死机），排在 P3 面板 DSC 之后 |
| **Flash** | rear flash LED (`white:flash`) via S2MPB02 | ✅ 已修复 | `s2mpb02-flash` 已注册 `/sys/class/leds/white:flash`（`max_brightness=12`），实测手电筒亮灭正常 |
| **NFC** | S3NRN82 probes as `nfc0` (`s3fwrn5`) | ✅ 驱动就绪（读卡未实测） | `s3fwrn5_i2c` 已成功 probe 为 `/sys/class/nfc/nfc0` |
| **Watchdog** | SoC watchdog fed by systemd + pstore panic log | ✅ 已修复 | `s3c2410-wdt`（`/dev/watchdog-s10e`，systemd 60s 喂狗）+ `ramoops@ff800000` pstore 已启用 |
| **RAM** | usable RAM + reclaim ~449 MiB vendor carve-outs | ✅ 已修复 | 已启用 `reserved_mem_skip`，可用内存从 6939 MiB 增至 **7436 MiB**（回收 +497 MiB） |
| **RTC** | S2MPS19 real-time clock | ✅ 已修复 | `s2mps19-rtc` 已注册 `/dev/rtc0`，开机自动同步系统时钟 |
| **Buttons** | power, volume, haptics | ✅ 已修复 | `gpio-keys`（电源/音量/Bixby）+ `max77693-haptic` 震动马达均正常 |

---

## S10 第 4 颗长焦摄像头实测硬件调研（来自本机原厂 `/dev/sda13` DTBO）

从 SM-G973N 原厂 `dtbo` 反编译确认，S10 第 4 颗长焦的真实硬件拓扑如下（与早先推测的 `S5K3M5` 不同）：
- **实际传感器**：**`S5K3M3`**（`fimc-is-3m3@2D`，`compatible = "samsung,exynos5-fimc-is-cis-3m3"`，`rev_reg = 0xa301`），而非 `S5K3M5`（`0x30d5`）；
- **I2C 与引脚**：`hsi2c_19` 地址 `0x2d`、`gpio_reset = <&gpg3 0>`、`gpio_ois_reset = <&gpg0 6>`、`mclk_ch = 0`（与 `S5K2L4` 共用 `cam_mclk0`）；
- **供电**：`s2mpb02` `ldo3` (`VDDD_1.05V_SUB`) / `ldo7` (`VDDIO_1.8V_SUB`) / `ldo11` (`VDDA_2.8V_SUB`) / `ldo12` (`VDDAF_2.8V_SUB`)；
- **关键约束（MIPI 硬件复用）**：通过 **`gpio_subcam_sel = <&gpg4 3>`** 与前置 `S5K3J1` 共用同一个 **`csis2`** 通道（当前默认电平路由给前置 `S5K3J1`）。要启用第 4 颗长焦，需：① 在 `s5k3p9.c` 新增 `S5K3M3` 寄存器模式表；② 给 `csis2` + `gpg4-3` 增加 `video-mux` / MIPI 切换支持（避免影响已正常出图的前置 `S5K3J1`）。

---

## 剩余待办

> 详细修复过程、实测数据、补丁归档（`patches/camera/`）与后续优化路线图见：[docs/2026-12-20-fullport-audio-camera-usb-bt-fix.md](docs/2026-12-20-fullport-audio-camera-usb-bt-fix.md)

1. **相机进阶优化（低风险）**：修复 Snapshot 成片 90° 方向/EXIF 标签、合入 PipeWire `framerate.patch`（支持 MFC 硬件编码录像）、实测标定 S10 `AK7374` AF 曲线（`scanMin`）、验证 `S5K2L4` 12MP 全画幅与 F1.5 光圈切换。
2. **P3 显示接管 & 挂起（Display DECON DSC + Suspend）**：给 `decon-kms` 实现 Exynos 9820 DSC 支持以接管 S10 `S6E3FA7 davinci1` 面板背光/开关屏，再启用 `s2idle`（`s10e-sleepd`）。
3. **可选增强 — S10 第 4 颗长焦（`S5K3M3`）**：为 `s5k3p9.c` 补 `S5K3M3` 模式表并在 `csis2` 引入 `gpg4-3` MIPI mux 切换。
