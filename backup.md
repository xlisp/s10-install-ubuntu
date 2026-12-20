
```
> 我重启了一下，正常的。那帮我备份一下系统吧，以免损毁，可以完整整个系统还原回去。 并写好备份还原的脚本和文档。

○ Thought for 2m 52s (Compression yields high performance across partition images, reducing core payloads significantly. Large root filesystem streaming via mul...)
● Ran 6 commands (+3 · adb shell 'ls -lh /r... · adb exec-out 'printf... · adb exec-out 'python...)
● Edited 3 files (.gitignore, backup-s10.sh, restore-s10.sh)
● Ran (chmod +x /Users/xlisp/PyPro/s10-install-ubuntu/scripts/backup-s10.sh /Users/xlisp/PyPro/s10-install-ubuntu/scripts/restore-s10.sh bash -n /Users/xlisp/Py...)
● Edited 1 file (BACKUP-AND-RESTORE.md)
● Ran 1 command, checked 1 task (ls -lh /Users/xlisp/PyPro/s10-install-ubuntu/backups/s10-backup-20261220-211547-system/ · task-1137) (ctrl+o to expand)

  已写好备份脚本 scripts/backup-s10.sh、一键还原脚本 scripts/restore-s10.sh 与完整指南 docs/BACKUP-AND-RESTORE.md，并已把 backups/ 加入 .gitignore。

  正在执行首次全系统完整备份：5 个关键分区镜像（sda14 U-Boot、sda15 Recovery、sda13 DTBO、sda3/7 EFS）和 /boot（28M）已备份完成，根文件系统 rootfs-sda31.tar.zst
  正在流式压缩传输（已传 808M），完成后会自动校验 zstd 完整性与 SHA256SUMS 并汇报结果。

○ Thought for 28.1s (Initial hypothesis that custom kernel modules were missing proves false upon inspecting the archive contents. Shell expansion inside double...)
● Ran 2 commands (cd /Users/xlisp/PyPr... ×2)
● Edited 1 file (backup-s10.sh)
● Ran 1 command, checked 1 task (cd /Users/xlisp/PyPro/s10-install-ubuntu/backups/latest adb exec-out 'dpkg-query -W' > dpkg-packages.txt f...) (ctrl+o to expand)

  已完成首次全系统黄金备份，并通过了 zstd 完整性测试、关键文件抽检与全部 SHA-256 校验！

  1. 本次备份实测结果

  • 备份目录：backups/s10-backup-20261220-211547-system/（backups/latest 软链已指向此目录，且 backups/ 已写入 .gitignore）
  • 总大小 / 耗时：959 MB / 89 秒（全部 10 个文件 shasum -a 256 -c SHA256SUMS 均 OK）
  • 已包含内容：
      • partitions/sda14-boot-uboot.img.zst（480 KB，U-Boot + DTB）
      • partitions/sda15-recovery.img.zst（32 MB，Recovery 救砖底包）
      • partitions/sda13-dtbo.img.zst（60 KB，原厂 DTBO）
      • partitions/sda3-efs.img.zst（908 KB）+ partitions/sda7-sec_efs.img.zst（1.7 MB，原厂 IMEI / MAC / 基带校准）
      • boot-sda28.tar.zst（28 MB，/boot/vmlinuz 等内核镜像）
      • rootfs-sda31.tar.zst（896 MB，完整 Ubuntu 26.04 + Phosh + 全部自编译驱动模块 + 相机/音频/休眠/4G 配置 + /var/lib/exynos-cp +
      /home/ubuntu，保留精确权限/xattrs/ACLs/数字属主）
      •
      backups/s10-backup-20261220-211547-system/metadata.env、backups/s10-backup-20261220-211547-system/MANIFEST.txt、backups/s10-backup-20261220-211547-system/dp
      kg-packages.txt（1,108 个包清单）、backups/s10-backup-20261220-211547-system/SHA256SUMS


  2. 脚本与文档

  • 备份脚本：scripts/backup-s10.sh（自动 systemd-inhibit 防中途休眠，支持 USB ADB / --ssh 和 --mode system|full）
  • 还原脚本：scripts/restore-s10.sh（还原前强制校验 SHA256SUMS，Mac 端实时解压流式 adb exec-in 写入——Recovery 无需 zstd 与额外空间；自动还原原分区 LABEL 与
  UUID，默认不触碰 EFS）
  • 完整文档：docs/BACKUP-AND-RESTORE.md

  3. 日常速查命令

    # 以后再做新备份（默认 ADB，system 模式约 1.5 分钟）
    ./scripts/backup-s10.sh

    # 系统坏了需要完整裸机还原（先进入 Recovery，确认 adb devices 显示 recovery）
    ./scripts/restore-s10.sh backups/latest --all
    adb reboot

    # 仅回退 U-Boot 或内核分区（无需清空根文件系统）
    ./scripts/restore-s10.sh backups/latest --only boot
    ./scripts/restore-s10.sh backups/latest --only kernel

  │ 建议把 backups/s10-backup-20261220-211547-system/ 顺手拷贝一份到外置硬盘或网盘做异地留底。

─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
>
─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
? for shortcuts
```
