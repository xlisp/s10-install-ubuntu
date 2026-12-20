# Samsung Galaxy S10 (SM-G973N / beyond1lte) Ubuntu 完整系统备份与灾难恢复指南

本文档说明如何使用本仓库提供的自动化脚本对已完美适配的 S10 Ubuntu 26.04 系统进行**完整镜像级 + 文件系统级备份**，以及在系统损毁、变砖、无法开机等任意场景下**无损一键还原**。

---

## 1. 备份内容清单（构成完整可独立启动系统的全部要素）

备份默认存放在仓库目录 `backups/s10-backup-YYYYMMDD-HHMMSS-<mode>/`（已在 `.gitignore` 中忽略，不会污染 Git 仓库），并自动维护 `backups/latest` 软链接指向最新一次有效备份：

| 文件路径 | 对应手机分区 / 路径 | 说明 |
| --- | --- | --- |
| `partitions/sda14-boot-uboot.img.zst` | `/dev/sda14` (`boot`) | U-Boot + 内嵌 `exynos9820-beyond1lte.dtb`（含 `&decon`、三摄、`S2MPB02 BUCK1/BB1` 等全部 DT） |
| `partitions/sda15-recovery.img.zst` | `/dev/sda15` (`recovery`) | LineageOS / TWRP Recovery（用于灾难恢复的救砖底包） |
| `partitions/sda13-dtbo.img.zst` | `/dev/sda13` (`dtbo`) | 三星原厂 DTBO 分区 |
| `partitions/sda3-efs.img.zst` | `/dev/sda3` (`efs`) | 三星原厂 EFS（含 IMEI / Wi-Fi / 蓝牙 MAC / 基带校准，珍贵保底） |
| `partitions/sda7-sec_efs.img.zst` | `/dev/sda7` (`sec_efs`) | 三星原厂 SEC_EFS |
| `boot-sda28.tar.zst` | `/dev/sda28` (`cache` / `ubuntu-boot` → `/boot`) | 内核镜像 `/boot/vmlinuz`（`7.2.15-s10e-2`）与备用内核 |
| `rootfs-sda31.tar.zst` | `/dev/sda31` (`userdata` / `ubuntu-root` → `/`) | 完整 Ubuntu 26.04 + Phosh + `/lib/modules` + `/etc` + `/usr/local` + `/var/lib/exynos-cp` + `/home/ubuntu`（保留精确权限、数字 UID/GID、xattrs、ACLs、软硬链接） |
| `metadata.env` | — | 机器可读分区元数据（精确 `LABEL`、`UUID`、内核版本、备份模式） |
| `MANIFEST.txt` | — | 人类可读系统清单（`blkid`、`lsblk`、`fstab`、`cmdline`、`df`） |
| `dpkg-packages.txt` | — | 完整已安装 Debian/Ubuntu 软件包与版本列表 |
| `SHA256SUMS` | — | 全部归档与分区镜像的 SHA-256 校验值（备份结束立即 `zstd -t` 验证，还原前强制校验） |

> **两种备份模式的区别**：
> - `--mode system`（默认，推荐，约 **1.4–2.0 GB**，耗时约 **1–2 分钟**）：备份 100% 完整可独立运行的 Ubuntu 系统（含全部驱动模块、自定义服务、相机/音频/休眠配置、`/home/ubuntu`、`/var/lib/exynos-cp`、`/root/libcamera-src`、`/root/sleepd-src`），自动排除虚拟文件系统（`/proc` `/sys` `/dev` `/run` `/tmp`）、8 GB 临时交换文件（`swapfile`）、APT 缓存和 10 GB 的 `/root/kernel` 编译中间目录。
> - `--mode full`（约 **4–5 GB**）：在 `system` 基础上额外包含 `/root/kernel` 内核源码与编译树、`/root/mm-build`（仍自动排除 8 GB `swapfile` 与虚拟文件系统）。

---

## 2. 如何执行备份（[`scripts/backup-s10.sh`](../scripts/backup-s10.sh)）

### 前置条件
- Mac 端已安装 `adb`、`zstd`、`shasum`（均已验证就绪）。
- 手机正常启动进入 Ubuntu，通过 USB 连接电脑（`adb devices` 显示 `s10-linux device`），或在同一局域网开启 SSH。
- 脚本会自动通过 `systemd-inhibit --what=sleep` 阻止 `s10e-sleepd` 在备份过程中休眠，无需手动亮屏看守。

### 常用命令
```bash
# 1. 默认：USB ADB 完整系统备份（system 模式，推荐）
./scripts/backup-s10.sh

# 2. 包含 /root/kernel 内核源码树的超大完整备份（full 模式）
./scripts/backup-s10.sh --mode full

# 3. 通过 Wi-Fi SSH 备份（无需插 USB 线）
./scripts/backup-s10.sh --ssh root@192.168.2.132

# 4. 指定自定义输出目录（例如外置硬盘）
./scripts/backup-s10.sh --out /Volumes/MyBackup/s10
```

备份完成后脚本会自动运行 `zstd -t` 与 `tar -tf` 完整性校验，并生成 `SHA256SUMS`。建议额外把 `backups/s10-backup-...` 拷贝一份到外置硬盘或 NAS。

---

## 3. 如何执行还原（[`scripts/restore-s10.sh`](../scripts/restore-s10.sh)）

还原脚本在写入手机前会**自动校验 `SHA256SUMS`**，并在 Mac 端实时解压 `.zst` 通过 `adb exec-in` 流式写入手机，因此 **Recovery 无需安装 `zstd`，也无需手机上预留临时存储空间**。

### 场景 A：系统彻底损坏 / 无法开机 → 全系统裸机一键还原（推荐）
1. **进入 Recovery 模式**：
   - 手机通过 USB 连接电脑。
   - 若系统还能响应 ADB：`adb reboot recovery`。
   - 若系统已卡死/黑屏：先长按 **电源键 + 音量下键 7 秒** 强制重启，黑屏瞬间立即改按 **音量上键 + Bixby 键 + 电源键** 直到进入 Recovery 界面。
   - 在 Mac 终端确认 `adb devices` 显示 `xxxxxxxx recovery`。
2. **执行一键全盘还原**：
   ```bash
   ./scripts/restore-s10.sh backups/latest --all
   ```
   - 脚本会依次完成：
     1. 校验 `SHA256SUMS`（任一文件损坏立即中止）；
     2. 要求输入 `YES` 二次确认；
     3. 恢复 `/dev/sda14`（U-Boot + DTB）并做**字节级 SHA-256 读回校验**；
     4. 格式化 `/dev/sda28`（保持原 `LABEL=ubuntu-boot` 与原 `UUID`）并恢复 `/boot`；
     5. 格式化 `/dev/sda31`（保持原 `LABEL=ubuntu-root` 与原 `UUID`）并恢复整个 Ubuntu `/` 根文件系统，补建 `/proc /sys /dev /run /tmp /boot /mnt /media` 挂载点与权限，最后执行 `e2fsck -fy` 检查；
     6. **默认绝不触碰 `/dev/sda3 (efs)` 与 `/dev/sda7 (sec_efs)`**，最大程度保护基带 IMEI。
3. **重启进入系统**：
   ```bash
   adb reboot
   ```

### 场景 B：局部精准还原（改坏了 U-Boot / 内核 / 某个配置，无需重刷全盘）
```bash
# 仅还原 U-Boot + DTB (/dev/sda14) — Recovery 或已开机的 Ubuntu 下均可运行
./scripts/restore-s10.sh backups/latest --only boot

# 仅还原内核分区 (/boot, /dev/sda28) — Recovery 或已开机的 Ubuntu 下均可运行
./scripts/restore-s10.sh backups/latest --only kernel

# 仅重刷根文件系统 (/, /dev/sda31) — 必须在 Recovery 模式下运行
./scripts/restore-s10.sh backups/latest --only rootfs

# 仅还原 Recovery 分区 (/dev/sda15)
./scripts/restore-s10.sh backups/latest --only recovery
```

### 场景 C：单文件提取恢复（误删了某个配置文件或驱动，不需要整盘还原）
```bash
# 在 Mac 上直接从备份中查看或提取单个文件，例如 /etc/phosh/phoc.ini
zstd -dc backups/latest/rootfs-sda31.tar.zst | tar -xOf - ./etc/phosh/phoc.ini

# 提取整个目录到 /tmp/recover 方便比对
mkdir -p /tmp/recover
zstd -dc backups/latest/rootfs-sda31.tar.zst | tar -xf - -C /tmp/recover ./etc/systemd/system
```

### 场景 D：恢复原厂 EFS（仅在 IMEI 丢失 / EFS 损坏时使用！）
> ⚠️ **高危操作警告**：日常还原切勿使用此选项；仅在明确确认 EFS 分区损坏时，才使用本机原始备份恢复：
```bash
./scripts/restore-s10.sh backups/latest --restore-efs
```

### 场景 E：如果连 Recovery 也进不去（极端变砖，只能进 Download Mode）
1. 长按 **音量下键 + Bixby 键** 同时插入 USB 线进入三星 Download Mode（蓝色界面）。
2. 使用 `heimdall` 或 Odin 刷回 `build/flash/recovery.img` 到 `RECOVERY` 分区、`build/flash/u-boot-fullport.img`（或解压后的 `sda14-boot-uboot.img`）到 `BOOT` 分区。
3. 重启进入 Recovery，按 **场景 A** 执行 `./scripts/restore-s10.sh backups/latest --all` 即可 100% 满血复活。

---

## 4. 手动校验已有备份是否完好

随时可在 Mac 上运行以下命令验证任意一份历史备份的完整性：
```bash
cd backups/latest
shasum -a 256 -c SHA256SUMS
```
全部输出 `OK` 即表示该备份零比特损坏，随时可用于恢复。
