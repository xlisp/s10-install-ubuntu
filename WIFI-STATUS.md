# S10 Wi-Fi 修复状态（2026-12-20 凌晨）

## ⚡ 第一步：先看手机是不是没电了！

mainline 内核的 **USB 充电不可靠**（wiki 也记录了电池显示异常放电）。手机今晚跑了 40 分钟 8 核满负载编译 + 重启，很可能**电池耗尽自动关机** —— 这也会表现为"USB 上完全找不到手机"，**不代表修复失败**。

→ 先把手机接电源/无线充电，等 1 分钟开机，然后按下面 A/B/C 走。

## 已完成的工作

## 已完成的工作

Wi-Fi 驱动栈已**完整部署**到手机（芯片=BCM4375，走 PCIe）：

1. **新内核**（7.2.0-rc2，含 `pcie-exynos9820` + `phy-exynos9820-pcie` + `brcmfmac` PCIe 4375 支持）
   - 手机上原生编译（上游 pinned commit `3030da6` = Nura 7.2.0-r2 的源码）
   - 已拷入 `/boot/vmlinuz`，旧内核备份在手机 `/root/kernel/vmlinuz-old-backup`
2. **模块**：`/lib/modules/7.2.0-rc2/` 已替换（新增 brcmfmac/brcmutil/bca/cyw/wcc，depmod 完成）
3. **固件**：`/lib/firmware/brcm/brcmfmac4375-pcie.{bin,txt,clm_blob}` 已就位
   - 从手机 Android vendor 分区提取；nvram 用的是 **semco CS01 "For_KOR" 韩版**（正配 SM-G973N）
4. **U-Boot**：重编并刷入（DT 加了 pcie0/pcie-phy/wlanen 节点；保留 usbdrd peripheral 模式保 USB 网卡）
   - 旧 U-Boot 备份：手机 `/root/kernel/boot-old-backup.img` + Mac `build/flash/boot-current-backup.img`

## 当前问题

重启后手机在 Mac 上**完全无 USB 枚举**（无 en6 网卡、无串口）。三种可能，看屏幕即可分辨：

### 情况 A：屏幕显示 U-Boot 菜单（Boot Ubuntu / Fastboot / ...）
→ 按音量键选第一项 **"Continue Boot"**，电源键确认。
- 若回到菜单且屏上有 `ERROR: failed to load /vmlinuz` → 拍照发我。
- 若正常进系统 → 直接跳到"验证 Wi-Fi"。

### 情况 B：屏幕已在 Phosh 桌面（手机其实开机成功了）
→ 只是 USB 网卡服务没起来。手机上开终端（桌面右滑）执行：
```
sudo /usr/local/sbin/usb-gadget-setup.sh
```
然后直接跳到"验证 Wi-Fi"。

### 情况 C：屏幕停着内核报错文字（kernel panic）
→ 拍照给我看错误内容。若要立刻恢复用机（回到今早的旧状态，无 Wi-Fi）：
1. 关机后按住 **音量下 + Bixby + 电源** 进 Download 模式
2. Mac 上执行：
```
cd ~/PyPro/s10-install-ubuntu
sudo build/Heimdall/build/bin/heimdall flash --BOOT build/flash/boot-current-backup.img
```
3. 回到 Ubuntu 后再执行：`sudo cp /root/kernel/vmlinuz-old-backup /boot/vmlinuz` 完全回到旧版本

## 验证 Wi-Fi（A/B 情况系统起来后）

```
ssh root@172.16.42.1        # 密码 ubuntu（若 Mac 的 en6 又丢了 IP，见下）
dmesg | grep -iE "pcie|brcm" | tail -20    # 应看到 pcie-exynos9820 探测 + brcmfmac 加载
ip link show wlan0
nmcli device wifi list                     # 应能扫到周围 WiFi
nmcli device wifi connect "你的WiFi名" password "密码"
ping -c3 bing.com
```

若 Mac 的 `en6` 又变成 169.254.x.x（链路抖动常见）：
```
# 手机串口或桌面上执行（免 sudo 需要 root）：
ip addr add 169.254.244.1/16 dev usb0
# 然后 Mac 上 ssh root@169.254.244.1
```

## 一句话总结

Wi-Fi 修复的所有组件都已装好并验证过一致性，就差开机点亮这一步。无论屏幕停在哪种状态，按上面 A/B/C 处理，最快 2 分钟、最坏 10 分钟可恢复。
