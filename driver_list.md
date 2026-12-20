

| Part | State |
| --- | --- |
| Display | 1080x2280 AMOLED (S6E3FA7) on DECON, taken over from the bootloader; brightness through `s10e_panel_bl`; calibrated "Natural" colour (the panel's mDNIe, set by the panel driver); panel self-refresh, so an idle screen sends no frames; an Always On Display whose analog clock the panel draws and ticks by itself in its low power mode, so the phone sleeps through it |
| GPU | Mali-G76 MP12 with panfrost, OpenGL ES 3.1, DVFS 156–702 MHz (simple_ondemand) |
| Touchscreen | S6SY761, double tap to wake |
| Wi-Fi | BCM4375 B1 on PCIe, 2.4 and 5 GHz (new Exynos 9820 PCIe driver, brcmfmac support for the 4375); stays associated while the phone sleeps and wakes it for unicast traffic |
| Bluetooth | BCM4375 B1 on UART, Bluetooth LE included |
| Sound | speaker and microphones through the CS47L93 codec and CS35L41 amps; media playback drives ABOX without its DSP firmware, calls use it; a call's downlink and uplink as PCMs of their own, at the rates the modem's voice path uses, for a GSM gateway; a system sleep waits until ABOX has been idle for a few seconds (a stopgap, see Sound below) |
| Modem | Shannon CP boots from the phone's own `radio` partition; voice calls with audio, SMS, LTE data (`rmnet0`, ~47/34 Mbit/s), APN from the SIM |
| Sensors | accelerometer (screen rotation), ambient light, proximity and compass through the BCM4775 sensor hub, through suspend and resume |
| Cameras | rear wide S5K2L4 with AK7375 autofocus, rear ultra-wide S5K3P9, front S5K3J1, through a new CSIS/write-DMA driver and libcamera's software ISP (tuning in `mobian/camera/`); the wide camera's full-size modes are off for now, so its photos are cut from 2016x1134 |
| Video | MFC hardware decode: H.264, HEVC, VP9; playback carries on through an s2idle; seeking keeps the queued frames |
| DisplayPort | USB-C DP alt mode to HDMI docks: 1080p60/120 with audio, a second CRTC on DECON2, HDMI CEC through docks that tunnel it; the link is trained again when a dock drops it |
| USB | device mode (networking), host mode with hubs, USB 3 SuperSpeed through docks, Type-C orientation from the MAX77705 |
| Battery | MAX77705 charger and fuel gauge; Qi wireless charging at 5 V through the charger's WCIN input; on a 0.5 A USB port it shows as charging, as Android does; without USB PD the input limit follows the Type-C current and BC1.2 detection (up to 1.8 A), as stock does |
| Suspend | the phone sleeps (s2idle) a few seconds after the screen goes off, whenever nothing needs it awake (`s10e-sleepd`); calls, SMS, Wi-Fi, the power key, a double tap and the charger wake it. Kernel timers stop while it sleeps (a WFI idle state for suspend to idle). About 200 mA asleep with Wi-Fi associated. The SoC's own sleep state is in the kernel but not used yet (below) |
| Flash | rear flash LED as torch and flash (`white:flash`); needs a device tree node that `mobian/uboot/` does not have yet |
| NFC | the S3NRN82 probes as `nfc0` (s3fwrn5); reading tags is untested; needs device tree nodes that `mobian/uboot/` does not have yet |
| Watchdog | the SoC watchdog, fed by systemd: a stalled SoC resets by itself, and the kernel log of a panic survives in pstore |
| RAM | 5464 MiB usable, after handing four of the vendor's camera and secure carve-outs (449 MiB) back to the kernel |
| RTC | S2MPS19 real-time clock |
| Buttons | power, volume, haptics |

=> 目标：

| 功能 | 我们现状 | 说明 |
| --- | --- | --- |
| 显示/GPU/触摸/Wi-Fi/4G | ✅ 已通 | 前几轮完成 |
| 蓝牙 BCM4375 UART | ❌ | 需 USI/clocks DT + hci_bcm |
| 传感器 BCM4775 | ❌ | 需 shub 驱动 + RAM patch 固件 |
| MFC 硬解 | ❌ | H.264/HEVC/VP9 |
| 电池/充电 MAX77705 | ❌ | 电量/充电/无线充 |
| USB host/USB3/Type-C 方向 | ⚠️ 仅 device | MAX77705 Type-C |
| 看门狗/pstore | ❌ | 死机自复位 |
| 手电筒/闪光灯 | ❌ | 需 DT 节点（上游自己都没发 DT） |
| NFC | ❌ | 同上 |
| 挂起 s2idle | ❌ | 上游核心成果（200mA 睡眠），依赖面板驱动 → 需给 S10 的 S6E3FA3 写面板驱动 |
| 声音 CS47L93+CS35L41 | ❌ | ABOX 栈，也是通话音频的前提 |
| 摄像头 | ❌ | CSIS write-DMA + libcamera 软 ISP，工作量最大 |

