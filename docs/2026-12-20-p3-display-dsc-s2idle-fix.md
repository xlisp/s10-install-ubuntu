# Samsung Galaxy S10 (SM-G973N / beyond1lte) P3 显示 DSC 接管、s2idle 深度休眠与全栈稳定性修复记录

- **日期**：2026-12-20
- **机型**：Samsung Galaxy S10 (`SM-G973N` / `beyond1lte`, Exynos 9820, 8 GB RAM / 128 GB UFS)
- **系统**：Ubuntu 26.04 LTS + Phosh 0.54 + Linux `7.2.15-s10e-2`
- **成果**：`driver_list.md` **20 / 20 驱动全部打通**，实现 `1440×3040` QHD+ Dual-DSC 原生显示接管（背光 / PSR / 开关屏 / 零拷贝 Panfrost KMSRO）与 `s2idle` 自动深度休眠 + Wi-Fi WoWLAN / 电源键 / 双击 / RTC 唤醒，并顺带根治了 `bcm4775-shub` 内核 Oops、`S2MPB02` 冷启动三摄供电缺失、`exynos-cpd` 4G 断网拒网、以及关机 `adbd` 卡顿四个关键问题。

---

## 1. 硬件勘误与 P3 显示接管（Exynos 9820 DECON0 Dual-DSC + S6E3HA9）

### 1.1 面板真实型号确认
- 早先根据 S10e (`beyond0lte`) 推测 S10 面板为 `S6E3FA7 davinci1`；经实机 DPU 寄存器只读探测与 LineageOS `lineage-24.0` 原厂驱动核对，确认 **SM-G973N (`beyond1lte`) 实际搭载 Samsung `S6E3HA9` (`beyond1 A3 S0`) 1440×3040 QHD+ Dynamic AMOLED 面板**（4-lane DSI Command Mode 898 Mbps，2-slice `720×40` Dual-DSC 3:1 压缩）。
- S-Boot 启动后实机寄存器快照（只读）：
  - `DECON0` (`0x19030000`)：`GLOBAL_CONTROL=0x113`，Window 5 on `IDMA_GF0`，`BLENDER_BG_IMAGE_SIZE_0=0x0be005a0`（`1440×3040`），`DATA_PATH_CONTROL_2=0x0b1`（Dual-DSC 0+1 激活），`OUTFIFO=0x0be000f0`。
  - `DSIM0` (`0x19080000`)：`RESOL=0x0be001e0`（`480×3040` 3:1 DSC 传输宽度），`CONFIG=0x04887cff`，`FIFOCTRL=0x1507`。
  - `SysMMU_DPUD0` (`0x190a0000`)：v7.3，接管后切换为 `CTRL=0x5` IOVA 翻译（`IDMA_GF0 BASE_Y=0xfc000000`）。

### 1.2 Handover 架构设计
- 因为设备树中 `pd_dpu` 保持常通（跨 `s2idle` 不掉电），S-Boot 初始化好的 `DECON0 + Dual-DSC0/1 + DSIM0` 完整压缩管线在翻转、PSR 空闲、开关屏与 `s2idle` 休眠唤醒期间始终保留。
- 因此无需重写 DECON/DSC 冷初始化序列，只需：
  1. 改造 `exynos9820-decon-kms.c`（补丁见 [`patches/display-sleep/exynos9820-decon-kms-dynamic-dsc.patch`](../patches/display-sleep/exynos9820-decon-kms-dynamic-dsc.patch)）：移除硬编码的 S10e `1080×2280`，从 `DECON_BLENDER_BG_IMAGE_SIZE_0` 动态读取真实分辨率（`1440×3040`），保留 S-Boot `dpath2=0x0b1` Dual-DSC 配置，并同时挂接 `DECON2 DP` 第二 CRTC（`card2-DP-1`）。
  2. 新增 [`panel-samsung-s6e3ha9-beyond1.c`](../patches/display-sleep/panel-samsung-s6e3ha9-beyond1.c)：实现 handover 模式的 `S6E3HA9` 面板驱动：
     - 背光控制：通过 Samsung AOR 寄存器（`0xB1` + `0xF7` 刷新，`0x0014..0x0BC9`）暴露 `/sys/class/backlight/19030000.display-controller.0`（0–255）。
     - 息屏（`disable`/`unprepare`）：发送 `DISPLAY_OFF (0x28)` + `SLEEP_IN (0x10)`（不动 reset GPIO 与 S2DOS05 电源）。
     - 亮屏（`prepare`/`enable`）：发送 `DSC Compression Mode (0x07)` + 原厂 128 字节 `1440×3040` PPS (`0x0A`) + `SLEEP_OUT (0x11)` + `SCALER`/`CASET`/`PASET`/`SET_AREA`/`TE_ON`/`ERR_FG`/`FFC`/`TSP_HSYNC`/`ISC`/`STM`/`GAMMA_MODE1` + 当前 AOR 背光 + `DISPLAY_ON (0x29)`。
  3. U-Boot DT（`exynos9820-beyond1lte.dts`）启用 `&decon` 与 `panel@0 { compatible = "samsung,s6e3ha9-beyond1"; reg = <0>; };`。
  4. 用户态适配：移除 `/etc/systemd/system/phosh.service.d/s10.conf` 中的 `WLR_RENDER_DRM_DEVICE`（启用零拷贝 Panfrost KMSRO），并在 [`/etc/phosh/phoc.ini`](../patches/display-sleep/phoc.ini) 为 `DSI-2` 配置 `1440x3040` `scale = 4`。

### 1.3 实测验证结果
- `exynos9820-decon-kms`：`taking over window 5, GF0 1440x3040 at 0xca000000 (dpath2=0x0b1 DSC)`，注册 `card2-DSI-2` + `card2-DP-1` + `fb0: exynosdrmfb`。
- `phoc`：直接打开 `/dev/dri/card2 (exynos)` + `EGL driver name: panfrost` (`OpenGL ES 3.1 Mesa 26.2.4`)，`1440x3040 @ 60.000 Hz`。
- 背光调节：sysfs `180 → 60 → 220 → 160` 全程 0 DSIM/DECON 报错。
- PSR 空闲刷新：静止画面 `frames_in_200ms=0`（`TRIG` 自动掩码）。
- 真实开关屏：`PowerSaveMode` `3 (Off)` → 2 秒 → `0 (On)` 全程 0 内核报错，恢复后 `TE` 60 Hz 与 PSR 正常。

---

## 2. s2idle 深度休眠与唤醒（`s10e-sleepd` + WoWLAN）

### 2.1 部署配置
- 在手机本机编译安装 `/usr/local/sbin/s10e-sleepd`，部署 [`s10e-sleepd.service`](../patches/display-sleep/s10e-sleepd.service) 与 [`s10e-sleepd.conf`](../patches/display-sleep/s10e-sleepd.conf)（息屏 5 秒后自动写 `freeze` 到 `/sys/power/state` 进入 `s2idle`）。
- 为用户 `ubuntu` 禁用 `gsd-power` 的笔记本自动挂起（`sleep-inactive-{battery,ac}-type = nothing`），保持 `sleep.target`/`suspend.target` masked，防止 NetworkManager/Phosh 误将 `s2idle` 唤醒当作开盖。
- 新增 [`/etc/modprobe.d/brcmfmac-hostwake.conf`](../patches/display-sleep/brcmfmac-hostwake.conf)（`options brcmfmac host_wake=gpa0:7`），启用 Wi-Fi OOB 唤醒中断 `IRQ 160 (brcmf_host_wake)` 与 WoWLAN 单播触发。

### 2.2 根治阻塞 s2idle 的上游内核 Oops（`bcm4775-shub`）
- **现象**：首次 `rtcwake -m freeze -s 8` 报 `Freezing user space processes failed after 20.006 seconds`，卡死进程为处于 `D` 状态的 `iio-sensor-proxy`（卡在 `shub_get_sample -> mutex_lock`）。
- **根因**：`bcm4775-shub.c` 中 `#define SENSOR_ACCEL 0`，`shub_probe()` 仅注册了 `ACC`/`LIGHT`/`PROX`，而 `SHUB_MAG`（指南针）推迟到固件启动后在 `shub_compass_work` 中注册；在此之前 `devm_kzalloc` 使 `h->sens[SHUB_MAG].type == 0 == SENSOR_ACCEL` 且 `wait` 队列未初始化。首个加速度采样到达时，`shub_sample()` 命中 `SHUB_MAG` 并调用 `wake_up(&s->wait)`，触发 `0xffffffffffffffe8` 空指针 Oops，导致 `bcm4775-shub` 持锁崩溃，进而把 `iio-sensor-proxy` 永久锁死在 `D` 状态。
- **修复**：补丁见 [`patches/display-sleep/bcm4775-shub-fix-null-waitq.patch`](../patches/display-sleep/bcm4775-shub-fix-null-waitq.patch)——在 `shub_probe()` 预先初始化所有槽位 `type = 0xff` 与 `init_waitqueue_head(&h->sens[i].wait)`，并在 `shub_sample()` 校验 `if (!s->indio || s->type != type) continue;`。
- **验证**：重启后 `bcm4775-shub` **0 Oops**，`iio-sensor-proxy` 健康运行（`Ssl`）。

### 2.3 s2idle 实测数据
1. **8 秒 `rtcwake -m freeze -s 8` 定点实测**：
   - `Freezing user space processes completed (elapsed 0.008 seconds)`，`Freezing remaining freezable tasks completed (elapsed 0.002 seconds)`。
   - 唤醒中断使能：`IRQ 149 (gpa2-3 触控双击)`、`IRQ 129 (gpa0-1 s2mps19 RTC)`、`IRQ 112 (gpa1-6 电源键)`、`IRQ 138 (gpa2-4 max77705 充电器)`、`IRQ 160 (gpa0-7 Wi-Fi)`。
   - 整 8 秒后由 `IRQ 129 (s2mps19)` 准时唤醒，`DPMS` 恢复 `On`，DECON/SysMMU/Wi-Fi/4G/ADB 零报错恢复。
2. **`s10e-sleepd` 真实自动休眠 + Wi-Fi WoWLAN 单播唤醒实测**：
   - `s10e-sleepd[16202]: slept 152.9 s, woken by IRQ 160 (brcmf_host_wake)` —— 手机息屏后自动深度休眠 152.9 秒，Wi-Fi 保持关联不断线，首包 SSH TCP SYN 即瞬间唤醒。

---

## 3. 同步根治的三项真机可靠性问题

### 3.1 冷启动 / 强重启后仅剩单镜头（`S2MPB02 BUCK1/BB1` 缺失）
- **现象**：软重启（从 Android/TWRP 过来）时 3 颗镜头均正常；一旦长按电源+音量下 7 秒强制重启（冷复位），仅剩 1 颗镜头，`s5k2l4 (4-0010)` 与 `s5k3p9 (2-002d)` 报 `-ENXIO`。
- **根因**：核对三星官方 `exynos9820-beyond1lte_common.dtsi` 发现，`S2MPB02` 的 `BUCK1`（1.3V）和 `BB1`（Buck-Boost 2.6–4.0V）均为 `regulator-always-on; regulator-boot-on;`，是相机 PMIC（含 `S2MPB03` 主摄供电）的总输入电源。冷复位后 `S2MPB02` 硬件默认关闭 `BUCK1` (`0x58`) 与 `BB1` (`0x5a`)，而我们原先抄自 `beyond0lte` 的 DT 漏写了这两个节点。
- **修复**：在 `exynos9820-beyond1lte.dts` 的 `&hsi2c_24 -> pmic@59 -> regulators` 中补全 `buck1` (`S2MPB02_BUCK1`) 与 `bb1` (`S2MPB02_BB`)，重编并三校验刷入 `/dev/sda14`（SHA256 `f3e2789be2d58a67afeef3cef359e8d8ece0730d0181720733f26f49d4b657ba`）。

### 3.2 移动场景 4G 长时间断网 + 红色感叹号（`exynos-cpd` APN 覆盖 Bug）
- **现象**：驾车经过繁华路段时 4G 长时间无信号且顶栏显示红色感叹号。
- **根因**：排查 `exynos-cpd` 与 `ModemManager` 日志发现：开机时 `sim_apns()` 为中国联通 (`46001`) 生成候选列表 `['3gnet', 'internet']`；第一次短暂掉线时下发 `'3gnet'` 随即 8 秒注册成功，但 `apn_tick()` 注册成功后**未清空** `self.apns`；几分钟后行车经过信号盲区超过 30 秒，它弹出残留的 `'internet'` 并通过 `GPRS 0d:14 SET` 写进 Shannon 基带，**覆盖了原本正常的 `'3gnet'`**，导致基站随后 40 分钟持续拒绝注册（`denied`）。
- **修复**：补丁见 [`patches/display-sleep/exynos-cpd-lock-apn.patch`](../patches/display-sleep/exynos-cpd-lock-apn.patch)——注册成功后立即清空 `self.apns = []` 锁定有效 APN；且当 `serviceproviders.xml` 已匹配运营商 APN 时，不再追加兜底 `'internet'`。

### 3.3 关机 / 重启时 `adbd.service` 触发 `dwc3 ep4in` 卡顿
- **根因**：`usb-gadget.service` 配置了 `RemainAfterExit=yes` 但缺少 `ExecStop`，关机时 UDC 未解绑就直接向 `adbd` 发送 `SIGTERM`，导致 `dwc3` 出现 `request ... was not queued to ep4in` 卡死。
- **修复**：在 [`/etc/systemd/system/usb-gadget.service`](../patches/display-sleep/usb-gadget.service) 添加 `ExecStop=/bin/sh -c 'echo "" > /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null || true'`，确保先干净解绑 UDC 再停止 `adbd`。

---

## 4. 补丁归档清单

所有内核补丁与系统配置文件已归档至 `patches/display-sleep/`：
- `exynos9820-decon-kms-dynamic-dsc.patch` — DECON0 动态分辨率 & Dual-DSC handover 补丁
- `panel-samsung-s6e3ha9-beyond1.c` — S10 `S6E3HA9` 1440×3040 DSC 面板驱动（AOR 背光 + 开关屏 PPS 恢复）
- `bcm4775-shub-fix-null-waitq.patch` — 修复传感器中枢空指针 Oops 及阻塞 `s2idle` 问题
- `exynos-cpd-lock-apn.patch` — 修复联通/各运营商 4G 附着 APN 被 `'internet'` 覆盖导致拒网的问题
- `s10e-sleepd.service` / `s10e-sleepd.conf` — `s2idle` 自动休眠守护进程配置
- `brcmfmac-hostwake.conf` — Wi-Fi OOB `gpa0:7` WoWLAN 唤醒模块参数
- `usb-gadget.service` — 含 `ExecStop` 自动解绑 `g1/UDC` 的 USB Gadget 服务
- `phoc.ini` — Phosh `DSI-2` `1440x3040` `scale=4` 输出配置
