# S10 Wi-Fi / 热重启触摸 / Panfrost GPU 修复记录（2026-12-20）

## 状态总结：全部已修复并实测通过 ✅

1. **Wi-Fi（BCM4375 PCIe Gen2 x1，`wlp1s0`）** — ✅ 已连通 2.4G/5G，开机自动重连
   - **根因排查**：
     - 昨天同步上游 U-Boot DT 时把 `ap2apm_mailbox` 的 `compatible` 改成了 `"samsung,exynos9820-mbox", "samsung,exynos850-mbox"`，丢失了内核 `3030da6`（`drivers/mailbox/exynos-mailbox.c`）唯一匹配的 `"google,gs101-mbox"`，导致 `acpm_ipc` / `s2mps19-pmic` / 触摸供电全挂。
     - 刷入修复后的 `build/flash/u-boot-wifi.img`（保留 `"google,gs101-mbox"` + `pcie0` + `wlanen` + `usbdrd peripheral`）后，PCIe Gen2 link up、BCM4375 固件加载成功、`wlp1s0` 出现。
     - Ubuntu 最小化镜像未预装 `wpasupplicant`，导致 NetworkManager 显示 `wlp1s0 unavailable`；安装 `wpasupplicant wireless-regdb iw rfkill` 后即可正常扫描并连接周围 Wi-Fi（1170 Mbit/s）。

2. **触摸屏热重启无响应（`s6sy761` 主线已知 bug）** — ✅ 已彻底修复
   - **根因**：`drivers/input/touchscreen/s6sy761.c` 缺少 `.shutdown` 回调，热重启时 `s2mps19-pmic` 供电（`ldo19m`/`ldo27m`）未断开；新内核启动时 `s6sy761_power_on()` 强制等待 `BOOT_COMPLETE` 事件但芯片未重启不会重发，直接返回 `-ENODEV`。
   - **修复补丁**：[patches/fix-s6sy761-warm-reboot.patch](patches/fix-s6sy761-warm-reboot.patch)
     - 新增 `s6sy761_shutdown()`：重启/关机前关闭感应并断开供电；
     - 强化 `s6sy761_power_on()`：未收到 `BOOT_COMPLETE` 时主动 `regulator_bulk_disable` → 延时 100ms → `regulator_bulk_enable` 硬断电复位并轮询重试，最后切回 Normal 模式并清事件栈。
   - **实测**：连续多次热重启 `s6sy761` 均一次初始化成功，触摸正常响应。

3. **Mali-G76 MC12 GPU 3D 硬件加速（Panfrost）** — ✅ 已开启并接入 Phosh
   - **内核**：启用 `CONFIG_DRM_PANFROST=m` + `CONFIG_DEVFREQ_THERMAL=y`，配置 `/etc/modules-load.d/panfrost.conf` 开机自动加载。
   - **验证**：`panfrost 1.6.0` 驱动 12 核 `mali-g76`（`shader_present=0x770077`），生成 `/dev/dri/renderD128` 与 `100–702 MHz` 12 档 `devfreq`；`eglinfo -B` 输出 `Mali-G76 MC12 (Panfrost)`（OpenGL 3.1 / OpenGL ES 3.1，Mesa 26.2.4）。
   - **Phosh 配置**：`/etc/systemd/system/phosh.service.d/s10.conf` 已切换为 `WLR_RENDERER=gles2` + `WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128`（旧软渲染配置备份在 `s10.conf.sw-backup`）。
