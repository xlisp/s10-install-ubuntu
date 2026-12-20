# S10 4G modem 修复记录（2026-12-20）

## 状态总结：✅ 全链路完成并实测通过（含重启持久化）

**实测数据**：LTE 注册（联通 46001，`+CEREG: 0,1` home）、SIM READY、信号 87%、rmnet0 数据（ping 0% 丢包 avg ~200ms、HTTP 204、HTTPS 200、DNS 正常）、**二次重启持久化：exynos-modem.service 自启 → cpboot 自动引导 CP → MM 自动识别 → NM 自动拨号，全程零干预**。

参考实现：[pulpoff/linux-beyond0lte](https://github.com/pulpoff/linux-beyond0lte)（S10e，同为 Exynos 9820，上游实测 LTE 注册、通话带音频、短信、rmnet0 数据 ~47/34 Mbit/s）+ [XDA 帖](https://xdaforums.com/t/linux-kernel-7-2-13-for-s10e-beyond0lte.4807070)。

## 架构

- **内核驱动 `drivers/misc/exynos9820-cp.c`**（见 patches/exynos9820-cp.c）：从手机的 `radio` 分区(/dev/sda16, 50MB TOC 镜像)引导片内 Shannon S5000AP CP → TOC/BOOT/MAIN/VSS 载入 `modem_if@f0000000`(185MB 保留内存) → EL3 monitor(SMCCC) 校验并锁 → PMU 释放复位 → MCU_IPC 邮箱(0x15920000)+环形缓冲通信。
- 暴露标准 modem_v1 接口：`/dev/umts_boot0`(引导 ioctls)、`umts_ipc0/1`(SIPC5 帧)、`umts_rfs0`(CP 远程文件系统)、`rmnet0`(raw-IP 数据)、`/dev/wwan0at0`(WWAN AT 端口，桥接 `/dev/umts_atbridge`)。
- **用户态**：`exynos-cpboot`(93 行 Python，引导 CP) + `exynos-cpd`(1162 行 Python，替代 rild：IPC/RFS/NV + AT 翻译)，都在 /usr/local/sbin。
- **NV**：CP 的 NV 数据在引导时经 XMIT_BOOT 注入（来自 `/var/lib/exynos-cp/nv_data.bin`），种子用 `debugfs -R dump` **只读**提取自 efs 分区(/dev/sda3)：nv_data.bin(1MB)+.md5+`/root/10*` rfs 文件。md5=md5(nv+`Samsung_Android_RIL`) 已验证一致。**永远不写 efs**；cpd 的 NV 写入只落 /var/lib/exynos-cp 副本（.orig 保留原件）。

## 实施步骤（全部已验证）

1. **内核模块（零风险）**：手机树加 `drivers/misc/exynos9820-cp.c`；`drivers/misc/Kconfig` 末尾追加 EXYNOS9820_CP（patches/kconfig-append.txt）、`Makefile` 追加 obj 行（patches/makefile-append.txt）；`scripts/config --module CONFIG_WWAN --module CONFIG_EXYNOS9820_CP`（注意 `-e` 会设成 =y，要 `--module`）。`make -j4 modules` → 两个 .ko 装入 `/lib/modules/7.2.0-rc2/kernel/{drivers/misc,net/wwan}/` + depmod。仓库配置已同步（patches/config-...aarch64）。
2. **U-Boot DT**（build/uboot/u-boot fork，3 处改动已在工作树，未提交）：
   - `exynos9820-beyond1lte.dts`：根节点加 `modem { compatible="samsung,exynos9820-cp"; reg=<0 0x15920000 0x180>,<0 0x15020000 0x4>; reg-names="mailbox","ap2cp-cfg"; interrupts=<GIC_SPI 41 IRQ_TYPE_LEVEL_HIGH>; memory-region=<&modem_if>; samsung,pmu-syscon=<&pmu_system_controller>; }`（PMU 节点 dtsi 里本来就有，无需加）
   - `exynos9820-common.dtsi`：`modem_if@f0000000` 加 `modem_if:` label
   - 构建：docs/2026-12-20-wifi-touch-panfrost-fix.md 的命令 + `SOURCE_DATE_EPOCH=1766000000`；`python3 -I assets/mkbootimg_lite.py --kernel uboot/out/u-boot.bin --out flash/u-boot-modem.img`
   - 验证方法：cmp u-boot-nodtb.bin（应仅版本串 git hash 差异）+ fdtdump u-boot.dtb 确认 modem 节点
3. **刷机（三重校验）**：备份 /dev/disk/by-partlabel/boot → /root/kernel/u-boot-premodem.img（sha256 45b76643；前 1112064 字节 hash = u-boot-wifi.img 2ee9c337 确认基线已知好）→ dd 刷 u-boot-modem.img(bs=4096 conv=fsync) → 回读 cmp 逐字节一致。**回滚**：`dd if=/root/kernel/u-boot-premodem.img of=/dev/disk/by-partlabel/boot`。
4. **用户态**：/usr/local/sbin/{exynos-cpboot,exynos-cpd}(755)、/etc/udev/rules.d/78-exynos-cp-net.rules、/etc/systemd/system/exynos-modem.service（已 enable）、NV 种子（见上）。
5. **验证序列**（全部实测通过）：
   - `modprobe exynos9820-cp` → probe 日志 "CP carve-out 0xf0000000 + 0xb900000, PMU says off" → 5 个 /dev/umts* + rmnet0 出现
   - `/usr/local/sbin/exynos-cpboot` → TOC(BOOT/MAIN 38MB/VSS/NV 1MB) → SEC mode2 re-init → SEC mode7/0 EL3 校验 → 双握手 0x900d→0xa00d / 0x9f00→0xaf00 → "CP up"
   - `exynos-cpd` → IPC 全通（PWR/NET/SMS/SEC 双通道）→ /dev/wwan0at0
   - AT via /dev/wwan0at0：`+CPIN: READY`、`+CSQ: 27,99`、`+COPS: 0,0,"46001",7`(**LTE**)、`+CEREG: 0,1`(home)
   - MM(generic plugin)：`[Samsung] SM-G970F`（CP 固件报的型号串），firmware G973NKOU7HWD1，signal 87%，packet service attached

## 数据通道（阶段5）

- **ModemManager 1.25.95 需打 3 补丁重编**（patches/mm-000[123].patch，目标 1.24.2 但 1.25.95 手动 patch 可用）：
  - 0001 QMI 通话期重试（可选）、**0002 bearer +CGACT/+CGCONTRDP net port**、**0003 generic plugin MM_BASE_MODEM_DATA_NET_SUPPORTED**
  - 关键：dpkg-source 拒绝 fuzz → 手动 `patch -p1` 后**清空 debian/patches/series** 再 dpkg-buildpackage
  - 装后 `apt-mark hold modemmanager`
- udev 规则已生效：rmnet0 带 `ID_MM_NET_CGACT=1`
- 连接：`nmcli connection add type gsm ifname rmnet0 apn 3gnet`（联通）→ `nmcli con up mobile`
- 一键关闭：`touch /etc/exynos-cp/disable`（服务 ConditionPathExists 挡住）

## 坑与注意

- **手机重启后时钟回 RTC（慢 95 天）**→ 每次 apt 前先 `date -us`（Mac 取 UTC）
- **USB 掉线后 adb offline**：UDC configfs 重绑修复（`echo "" > /sys/kernel/config/usb_gadget/g1/UDC; sleep 2; echo 10c00000.usb > .../UDC`）；Mac 端口僵死时需物理重插。ssh/scp 走 Wi-Fi（手机 IP 192.168.2.132，root 密钥已装：Mac ~/.ssh/id_ed25519 → 手机 /root/.ssh/authorized_keys）
- **sudo over ssh 的密码要给 sudo 而不是 ssh**：`sudo -S -p "PW:"` 配 expect，或装密钥（推荐）
- MM 重启后 modem 不出现 → `udevadm trigger --subsystem-match=wwan; systemctl restart ModemManager`
- cpd 会 `exynos-callaudio start/stop`（通话音频，依赖 ABOX 声卡栈——我们还没有，缺失时优雅跳过，不影响数据/短信）
