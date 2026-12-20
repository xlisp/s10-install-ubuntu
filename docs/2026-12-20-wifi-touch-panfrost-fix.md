# Galaxy S10 (Exynos 9820) Wi-Fi、热重启触摸、Mali-G76 Panfrost GPU 修复全记录与代码明细（2026-12-20）

本文档完整记录 2026-12-20 修复 **Wi-Fi 不可用**、**触摸屏冷/热重启无响应** 以及开启 **Mali-G76 MC12 GPU 硬件加速（Panfrost）** 涉及的**全部代码修改、完整 diff、手机端配置文件与复现命令**。

---

## 修改文件清单总览

| 模块 | 文件位置 | 作用 |
|---|---|---|
| U-Boot 设备树（子仓库） | `build/uboot/u-boot/dts/upstream/src/arm64/exynos/exynos9820.dtsi`（commit `51fe217f`） | `ap2apm_mailbox` 补回 `"google,gs101-mbox"` 兼容，恢复 ACPM / PMIC / 触摸供电 |
| Linux 内核驱动补丁 | `patches/fix-s6sy761-warm-reboot.patch`（作用于手机 `/root/kernel/linux/drivers/input/touchscreen/s6sy761.c`） | 根治主线 `s6sy761` 热重启触摸失灵 |
| Linux 内核配置 | `patches/config-exynos9820-7.2-wifi-touch-panfrost.aarch64`（对应手机 `/root/kernel/linux/.config`） | 启用 `CONFIG_DRM_PANFROST=m`、`CONFIG_DEVFREQ_THERMAL=y` 等 |
| 手机系统配置（Wi-Fi） | 安装 `wpasupplicant`、`wireless-regdb`、`iw`、`rfkill` | 补齐 NetworkManager Wi-Fi 所需的 D-Bus `wpa_supplicant` 服务 |
| 手机系统配置（GPU 自动加载） | `/etc/modules-load.d/panfrost.conf` | 开机自动加载 `panfrost.ko`，早于 Phosh 生成 `/dev/dri/renderD128` |
| 手机系统配置（Phosh 硬件渲染） | `/etc/systemd/system/phosh.service.d/s10.conf` | 将 `phoc` 从 `pixman` CPU 软渲染切换为 `gles2` + `/dev/dri/renderD128` 硬件加速 |

---

## 修复一：U-Boot DT `ap2apm_mailbox` 兼容性回归（修复 ACPM / PMIC / 触摸供电）

### 1. 根因分析
此前同步上游 `chiffathefox/u-boot`（commit `5d39e153`）以加入 PCIe/Wi-Fi 节点时，顺带把 `exynos9820.dtsi` 中 `ap2apm_mailbox` 的 `compatible` 改成了：
- `"samsung,exynos9820-mbox", "samsung,exynos850-mbox"`

但手机上运行的内核 `7.2.0-rc2`（commit `3030da6`）的 `drivers/mailbox/exynos-mailbox.c` 只认 `"google,gs101-mbox"`：
```c
static const struct of_device_id exynos_mbox_match[] = {
	{ .compatible = "google,gs101-mbox" },
	{},
};
```
导致连锁故障：`ap2apm_mailbox` 未绑定 → `acpm_ipc` 永远等待 → `s2mps19-pmic` 未初始化 → 触摸屏供电 `ldo19m`（`tsp_io`）与 `ldo27m`（`tsp_avdd`）缺失 → `s6sy761` 触摸屏即使冷启动也永久卡在 `-EPROBE_DEFER`。

### 2. 代码修改（U-Boot 子仓库 `build/uboot/u-boot`）
```diff
diff --git a/dts/upstream/src/arm64/exynos/exynos9820.dtsi b/dts/upstream/src/arm64/exynos/exynos9820.dtsi
index 15eeb3d7..72c39009 100644
--- a/dts/upstream/src/arm64/exynos/exynos9820.dtsi
+++ b/dts/upstream/src/arm64/exynos/exynos9820.dtsi
@@ -1287,7 +1287,8 @@
 
 		ap2apm_mailbox: mailbox@15900000 {
 			compatible = "samsung,exynos9820-mbox",
-				     "samsung,exynos850-mbox";
+				     "samsung,exynos850-mbox",
+				     "google,gs101-mbox";
 			reg = <0x15900000 0x1000>;
 			clocks = <&cmu_apm CLK_GOUT_APM_MAILBOX_APM_AP_PCLK>;
 			clock-names = "pclk";
```

### 3. 编译与刷入命令（Mac 端）
```bash
cd ~/PyPro/s10-install-ubuntu/build/uboot/u-boot
export PATH="$HOME/tools/bash52/bin:$HOME/tools/gnubin:/usr/local/opt/make/bin:$PATH"
export OPENSSL3="$(brew --prefix openssl@3)"
gmake O=../out CROSS_COMPILE=aarch64-linux-musl- \
  HOSTCFLAGS="-I$OPENSSL3/include" HOSTLDFLAGS="-L$OPENSSL3/lib" -j8

cd ~/PyPro/s10-install-ubuntu/build
python3 -I assets/mkbootimg_lite.py --kernel uboot/out/u-boot.bin --out flash/u-boot-wifi.img

# 进入 LineageOS Recovery -> Advanced -> Enter fastboot（fastbootd）刷入
fastboot flash boot flash/u-boot-wifi.img
fastboot reboot
```

---

## 修复二：Wi-Fi（BCM4375）用户态 `wpasupplicant` 缺失

### 1. 现象与根因
刷入修复版 `u-boot-wifi.img` 后，内核硬件层其实已经完全跑通：
```text
exynos9820-pcie 13f00000.pcie: PCIe Gen.2 x1 link up
pci 0000:01:00.0: [14e4:4475] type 00 class 0x028000 PCIe Endpoint
brcmfmac: brcmf_c_preinit_dcmds: Firmware: BCM4375/5 wl0: Jul 19 2022 10:52:21 version 18.41.117 (B1 Network/rsdb) FWID 01-1b4772fd
brcmfmac 0000:01:00.0 wlp1s0: renamed from wlan0
```
但 `nmcli dev status` 显示 `wlp1s0 unavailable`，查 `journalctl -u NetworkManager` 发现明确报错：
```text
device (wlp1s0): Couldn't initialize supplicant interface: Failed to D-Bus activate wpa_supplicant service
```
原因是最小化 Ubuntu rootfs 未安装 `wpasupplicant`。

### 2. 修复命令（在手机上执行）
```bash
apt-get update
apt-get install -y --no-install-recommends wpasupplicant wireless-regdb iw rfkill
systemctl enable --now wpa_supplicant
systemctl restart NetworkManager

# 验证扫描
nmcli device wifi rescan
nmcli device wifi list
```
安装完成后立即扫到 2.4G / 5G 热点（最高 1170 Mbit/s），Phosh 设置中可直接连接 Wi-Fi 并开机自动重连。

---

## 修复三：主线 `s6sy761` 触摸屏热重启失灵（内核驱动补丁）

### 1. 根因分析
在 `drivers/input/touchscreen/s6sy761.c` 中存在两个缺陷：
1. **缺少 `.shutdown` 回调**：执行 `reboot` / `poweroff` 时没有关闭 `ldo19m`（1.8V `tsp_io`）和 `ldo27m`（3.0V `tsp_avdd`），触摸芯片在热重启过程中一直保持通电。
2. **`s6sy761_power_on()` 死等 `BOOT_COMPLETE` 事件**：新内核启动后调用 `regulator_bulk_enable()` 时由于电源本身未断过，芯片不会重新上电自检、也不会重新产生 `S6SY761_INFO_BOOT_COMPLETE` 事件。驱动读取首个事件失败后直接返回 `-ENODEV`，触摸屏彻底失灵直到长按电源强制冷启动。

### 2. 完整代码 diff（[patches/fix-s6sy761-warm-reboot.patch](../patches/fix-s6sy761-warm-reboot.patch)）
```diff
diff --git a/drivers/input/touchscreen/s6sy761.c b/drivers/input/touchscreen/s6sy761.c
index e62d3181f..02e719ffc 100644
--- a/drivers/input/touchscreen/s6sy761.c
+++ b/drivers/input/touchscreen/s6sy761.c
@@ -319,11 +319,41 @@ static struct attribute *s6sy761_sysfs_attrs[] = {
 };
 ATTRIBUTE_GROUPS(s6sy761_sysfs);
 
-static int s6sy761_power_on(struct s6sy761_data *sdata)
+static bool s6sy761_is_boot_complete(const u8 *buffer)
+{
+	u8 event = (buffer[0] >> 2) & 0xf;
+
+	return (event == S6SY761_EVENT_INFO ||
+		event == S6SY761_EVENT_VENDOR_INFO) &&
+	       buffer[1] == S6SY761_INFO_BOOT_COMPLETE;
+}
+
+static int s6sy761_check_boot_complete(struct s6sy761_data *sdata)
 {
 	u8 buffer[S6SY761_EVENT_SIZE];
-	u8 event;
-	int ret;
+	int i, ret;
+
+	for (i = 0; i < S6SY761_EVENT_COUNT; i++) {
+		ret = i2c_smbus_read_i2c_block_data(sdata->client,
+						    S6SY761_READ_ONE_EVENT,
+						    S6SY761_EVENT_SIZE,
+						    buffer);
+		if (ret < 0)
+			return ret;
+
+		if (s6sy761_is_boot_complete(buffer))
+			return 0;
+
+		if (!buffer[0])
+			break;
+	}
+
+	return -EAGAIN;
+}
+
+static int s6sy761_power_on(struct s6sy761_data *sdata)
+{
+	int ret, tries;
 
 	ret = regulator_bulk_enable(ARRAY_SIZE(sdata->regulators),
 				    sdata->regulators);
@@ -332,20 +362,35 @@ static int s6sy761_power_on(struct s6sy761_data *sdata)
 
 	msleep(140);
 
-	/* double check whether the touch is functional */
-	ret = i2c_smbus_read_i2c_block_data(sdata->client,
-					    S6SY761_READ_ONE_EVENT,
-					    S6SY761_EVENT_SIZE,
-					    buffer);
-	if (ret < 0)
-		return ret;
-
-	event = (buffer[0] >> 2) & 0xf;
-
-	if ((event != S6SY761_EVENT_INFO &&
-	     event != S6SY761_EVENT_VENDOR_INFO) ||
-	    buffer[1] != S6SY761_INFO_BOOT_COMPLETE) {
-		return -ENODEV;
+	/*
+	 * On cold boot the controller queues a BOOT_COMPLETE event right after
+	 * its rails come up. On a warm reboot (or when rails stayed enabled
+	 * across reboot), that event was already consumed so force a full
+	 * regulator power-cycle before giving up.
+	 */
+	ret = s6sy761_check_boot_complete(sdata);
+	if (ret) {
+		dev_info(&sdata->client->dev,
+			 "no boot complete event (%d), power-cycling touchscreen\n",
+			 ret);
+
+		regulator_bulk_disable(ARRAY_SIZE(sdata->regulators),
+				       sdata->regulators);
+		msleep(100);
+
+		ret = regulator_bulk_enable(ARRAY_SIZE(sdata->regulators),
+					    sdata->regulators);
+		if (ret)
+			return ret;
+
+		msleep(140);
+
+		for (tries = 0; tries < 10; tries++) {
+			ret = s6sy761_check_boot_complete(sdata);
+			if (!ret)
+				break;
+			msleep(20);
+		}
 	}
 
 	ret = i2c_smbus_read_byte_data(sdata->client, S6SY761_BOOT_STATUS);
@@ -356,6 +401,11 @@ static int s6sy761_power_on(struct s6sy761_data *sdata)
 	if (ret != S6SY761_BS_APPLICATION)
 		return -ENODEV;
 
+	/* ensure normal mode and clear any stale queued events */
+	i2c_smbus_write_byte_data(sdata->client,
+				  S6SY761_APPLICATION_MODE, S6SY761_APP_NORMAL);
+	i2c_smbus_write_byte(sdata->client, S6SY761_CLEAR_EVENT_STACK);
+
 	/* enable touch functionality */
 	ret = i2c_smbus_write_word_data(sdata->client,
 					S6SY761_TOUCH_FUNCTION,
@@ -503,6 +553,14 @@ static void s6sy761_remove(struct i2c_client *client)
 	pm_runtime_disable(&client->dev);
 }
 
+static void s6sy761_shutdown(struct i2c_client *client)
+{
+	struct s6sy761_data *sdata = i2c_get_clientdata(client);
+
+	i2c_smbus_write_byte(client, S6SY761_SENSE_OFF);
+	s6sy761_power_off(sdata);
+}
+
 static int s6sy761_runtime_suspend(struct device *dev)
 {
 	struct s6sy761_data *sdata = dev_get_drvdata(dev);
@@ -565,6 +623,7 @@ static struct i2c_driver s6sy761_driver = {
 	},
 	.probe = s6sy761_probe,
 	.remove = s6sy761_remove,
+	.shutdown = s6sy761_shutdown,
 	.id_table = s6sy761_id,
 };
```

### 3. 应用与增量编译命令（手机上执行，约 30 秒）
```bash
cd /root/kernel/linux
patch -p1 < /root/kernel/fix-s6sy761-warm-reboot.patch
make -j8 Image
cp arch/arm64/boot/Image /boot/vmlinuz
chown root:root /boot/vmlinuz
sync /boot
```

---

## 修复四：开启 Mali-G76 MC12 GPU 3D 硬件加速（Panfrost）

### 1. 内核配置修改
U-Boot 设备树中已包含 `gpu@18500000`（`compatible = "samsung,exynos9820-mali", "arm,mali-bifrost"`）与 12 档 `gpu_opp_table`（100 MHz ~ 702 MHz），原内核 `.config` 仅关闭了 `CONFIG_DRM_PANFROST`。

核心 `.config` 变更（完整配置见 [patches/config-exynos9820-7.2-wifi-touch-panfrost.aarch64](../patches/config-exynos9820-7.2-wifi-touch-panfrost.aarch64)）：
```diff
-# CONFIG_DEVFREQ_THERMAL is not set
+CONFIG_DEVFREQ_THERMAL=y
+CONFIG_DRM_SCHED=m
-# CONFIG_DRM_PANFROST is not set
+CONFIG_DRM_PANFROST=m
-# CONFIG_IOMMU_IO_PGTABLE_LPAE is not set
+CONFIG_IOMMU_IO_PGTABLE=y
+CONFIG_IOMMU_IO_PGTABLE_LPAE=y
+CONFIG_WANT_DEV_COREDUMP=y
+CONFIG_DEV_COREDUMP=y
```

### 2. 增量编译内核与模块（手机上执行，约 1 分钟）
> **注意**：手机重启后若尚未 NTP 同步时间，系统时钟可能早于源码文件时间戳，导致 `make` 跳过配置更新，因此编译前先同步时间并 `touch .config`。

```bash
cd /root/kernel/linux
./scripts/config --module DRM_PANFROST --enable DEVFREQ_THERMAL
touch .config
make olddefconfig
make -j8 Image modules

rm -rf /root/kernel/modstage
make INSTALL_MOD_PATH=/root/kernel/modstage modules_install
rm -f /root/kernel/modstage/lib/modules/7.2.0-rc2/{build,source}
rsync -a --delete /root/kernel/modstage/lib/modules/7.2.0-rc2/ /lib/modules/7.2.0-rc2/
depmod -a 7.2.0-rc2

cp arch/arm64/boot/Image /boot/vmlinuz
chown root:root /boot/vmlinuz
sync /boot
```

### 3. 手机端系统配置

1. **开机自动加载 `panfrost`**（`/etc/modules-load.d/panfrost.conf`）：
   ```text
   panfrost
   ```

2. **将 Phosh 从 CPU 软渲染切换为 Mali-G76 硬件渲染**（`/etc/systemd/system/phosh.service.d/s10.conf`）：
   ```ini
   [Service]
   Environment=WLR_RENDERER=gles2
   Environment=WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128
   Environment=WLR_NO_HARDWARE_CURSORS=1
   Environment=MOZ_ENABLE_WAYLAND=1
   ```
   *(原 CPU 软渲染配置已备份在 `/etc/systemd/system/phosh.service.d/s10.conf.sw-backup`，如遇问题可随时还原。)*

### 4. 实机验收结果
- **内核初始化（`dmesg`）**：
  ```text
  [    0.976537] input: s6sy761 as /devices/platform/soc@0/104b00c0.usi/104b0000.i2c/i2c-0/0-0048/input/input1
  [    1.593213] panfrost 18500000.gpu: clock rate = 156000000
  [    1.594339] panfrost 18500000.gpu: mali-g76 id 0x7211 major 0x0 minor 0x0 status 0x0
  [    1.594358] panfrost 18500000.gpu: shader_present=0x770077 l2_present=0x1
  [    1.595432] [drm] Initialized panfrost 1.6.0 for 18500000.gpu on minor 1
  ```
  *(注：`error -ENODEV: _opp_set_regulators: no regulator (mali) found` 为无害提示，Exynos 9820 GPU 调压由 ACPM 固件接管，不影响 Panfrost 和 12 档 `devfreq` 调频。)*
- **Mesa 渲染器验证（`eglinfo -B`）**：
  ```text
  OpenGL core profile renderer: Mali-G76 MC12 (Panfrost)
  OpenGL core profile version: 3.1 Mesa 26.2.4-1ubuntu1~26.04.1
  OpenGL ES profile renderer: Mali-G76 MC12 (Panfrost)
  OpenGL ES profile version: OpenGL ES 3.1 Mesa 26.2.4-1ubuntu1~26.04.1
  ```
- **Phosh 合成器句柄验证（`ls -la /proc/$(pgrep -x phoc)/fd/`）**：
  `phoc` 同时打开 `/dev/dri/renderD128`（Panfrost GPU 渲染）与 `/dev/dri/card0`（`simpledrm` 扫描输出）。

---

## 附：今天额外踩到的一个坑（避坑记录）

- **在 `systemd` 运行中手动用 `date -u -s` 向前跳变数月系统时间**：会导致正在启动的 `phosh.service` 触发 `start-post operation timed out` 退出到 tty1，甚至导致 `systemd` D-Bus 会话超时卡顿。
- **解法**：若调试时手动改了大幅跳变的系统时间，改完配置后直接 `sync && reboot -f` 重启一次，系统即恢复正常（`phosh.service` 正常启动且 SSH 秒连）。
