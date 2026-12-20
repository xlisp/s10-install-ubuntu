
## /Users/xlisp/CppPro/linux-beyond0lte

```
本地克隆更好——立即用起来。先验证克隆完整性，停掉多余的后台下载（Mac tar + 手机 clone），然后打包推手机：

乌龙了——`pkill -f "git clone"` 把自己的 SSH shell 也杀了（命令行里含同串）。用字符类技巧重试：

网络通的，SSH 端口开着。重试：

手机侧已清干净。直接流式传输（git archive → ssh tar），不落临时文件：

内核树到位（1.8GB）。配置并启动手机端编译：

配置就绪（SIMPLEDRM=y 保显示、看门狗/TypeC 内建，版本号 7.2.x-s10e-2 与旧模块目录共存）。后台开编：

构建跑起来了。趁机研究用户态部署集（蓝牙地址/看门狗/传感器规则/固件种子/USB watch）：

用户态方案成型。查 sensorhub 固件补丁是否在 zip 里、对比 modem service 差异、查手机挂起掩码状态和构建进度：

挂起已掩码（安全）、modem service 无差异、构建进行中。趁机找 BCM4775 固件补丁的源头（三星 GPL 内核源码里的 `bbd_patch_file_beyond.h`）：

[corsicanu/android_kernel_samsung_universal9820](https://github.com/corsicanu/android_kernel_samsung_universal9820) 是三星原厂内核镜像。稀疏克隆只取 sensorhub 目录，转换成补丁固件：

格式明确了（driver 要 lhd 文本格式，header 就是带引号的版本）。转换并部署：

补丁转换成功（909KB）。存档 + 推手机 + 装用户态依赖：

意外之喜：手机时钟现在是准的（05:20 UTC）——modem 的 IPC 在从网络同步时间。继续固件种子 + 用户态配置部署：

MFC 固件名要改成驱动的请求名（s5p-mfc-v13.fw）：

构建还需较久。趁机准备 P3（S10 面板驱动 S6E3FA3）——稀疏拉取原厂面板驱动做参考：

corsicanu 的镜像只带 S10e 面板。换 LineageOS 的 universal9820 完整源查 S10 的面板型号：

确认 S10 = S6E3FA3，下游驱动在 [Whatawurst/android_kernel_samsung_exynos9820](https://github.com/Whatawurst/android_kernel_samsung_exynos9820)。稀疏拉取评估移植工作量：

Whatawurst 也没有 s6e3fa3——可能 S10 也用 S6E3FA7！查 s6e3fa7 目录里的机型头文件：

S10 面板确认为 **S6E3FA7 davinci1 变体**（同一 DDIC 家族，1440×3040）——P3 面板移植 = 参照 pulpoff 的 beyond0 文件 + 下游 davinci1 表格，工作量可控。查构建进度：

构建正常推进（529 个编译单元）。查手电筒/闪光灯驱动找 DT 节点需求（P2 收尾项）：

闪光灯 = S2MPB02 相机 PMIC 内置（`CONFIG_LEDS_S2MPB02_FLASH=m`）——归入 P5 相机 PMIC 一起做。先写好部署脚本（构建完即执行），并查进度：

构建还需 ~40 分钟。挂后台监视器等完成，同时读 P3/P4 的用户态（sleepd/音频配置）：

UCM 音频配置就位（S10e 卡名一致）。趁构建读面板驱动结构，为 P3 的 davinci1 移植做准备：

趁构建继续，核对部署路径细节（/boot 是不是 CACHE 分区挂载）：

/boot = CACHE 分区（sda28）确认。剩余时间开始 P3 面板移植的案头工作——通读 beyond0 面板驱动的机型相关部分：

davinci1 全套表格都在。提取 S10 的显示模式参数：

**重大发现**：S10 面板是 DSC 压缩面板（PPS: QHD 2960x1440）——比 S10e 的直通面板复杂。查 pulpoff 的 decon-kms 是否支持 DSC：

他们的 decon-kms **没有 DSC 支持**（1994 行零命中）——这就是 pulpoff 没做 S10/S10+ 的根本原因。P3（显示接管+挂起）需要自研 DSC 支持，是真正的深水区，放到 P2/P4/P5 之后攻坚。调整优先级：**P2 → P4 声音 → P5 相机 → P3 显示/挂起 → P6**。

验证他们的 config 包含我们的 modem 驱动，并查构建进度：

config 全覆盖（NFC/CP/modem/充电/MADERA/ABOX）。预读 P4 音频用户态：

检查他们的 s6sy761 是否已含我们修过的热重启 bug（否则 P2 刷机后触摸会失效）：

他们的树没有我们的触摸热重启修复。查构建是否已编译到 input 子系统，没有就立刻打上：

还没编译到——立刻打补丁，让当前构建直接带上：

触摸修复已打进当前构建。预组装 P4 音频部署包：

构建到 lib/（约一半）。继续 P5 相机案头准备——查他们内核支持的传感器驱动：

他们的内核**居然有 s5k3m5.c（S10 长焦）**！查全部相机传感器配置：

P5 相机案头完成：`s5k3p9.c` 是家族驱动（含 s5k3j1/s5k2l4 模式表），加上 `s5k3m5.c`——**S10 全部 4 颗摄像头（广角 S5K2L4 / 长焦 S5K3M5 / 超广 S5K3P9 / 前置 S5K3J1）内核驱动齐备**。

**当前状态小结**（等待手机端内核编译完成，预计还需 20-40 分钟）：

| 阶段 | 状态 |
|---|---|
| **DT 合并** | ✅ 编译通过：蓝牙/传感器/MFC/ABOX音频/codec+双功放/NFC/Type-C/电池/看门狗/modem/WiFi 全节点就位，触摸修复已打进当前构建 |
| **P2 用户态** | ✅ 已部署：看门狗规则+systemd 喂狗、传感器挂载矩阵、蓝牙地址服务（efs 读取）、NM 稳定 MAC、固件全套（BT hcd/MFC/calliope/BCM4775 补丁——已从三星 GPL 源码转换）、bluez+iio-sensor-proxy |
| **内核构建** | ⏳ 986/约2500 编译单元，7.2.x-s10e-2 |
| P4 声音包 | 📦 已组装（UCM+callaudio+callaudiod+wireplumber，部署时把 `user` 改 `ubuntu`）|
| P5 相机 | 📋 驱动确认齐全（s5k3p9 家族驱动覆盖 3 颗 + s5k3m5 长焦独立驱动），待 DT 适配 |
| P3 显示/挂起 | ⚠️ 关键发现：S10 面板是 **DSC 压缩面板**，pulpoff 的 decon-kms 无 DSC 支持——需自研，排最后 |

构建完成通知到达后：装模块 → 换 vmlinuz（旧内核备份）→ 三重校验刷 u-boot-fullport.img → 重启 → 逐项验证 P1 回归 + P2 全部功能。
```

=> now:

```
旧监视器在换班间隙误报（gmake 进程短暂消失）。确认新构建还在跑、新监视器还活着：

已执行 1 命令
新构建也失败了。看第二段完整日志找新错误：

已执行 1 命令
第二波错误：modpost（模块必需工具）缺 <byteswap.h>（又一个 glibc 头）。继续从 musl 抽头文件补 shim（byteswap.h + 顺手把 endian.h 也备上）：

已执行 1 命令
hash.h/list.h 那些是内核内部头（kbuild 自己带 -I 路径，虚警）——真正的缺口就是 byteswap.h 和 elf.h，都补上了。重启构建：

已执行 2 命令
musl 的 byteswap.h 牵出 features.h 依赖链——直接换成 5 行的编译器内建版，无任何依赖：

已执行 2 命令
file2alias 在 uuid->b 上炸了——典型的 macOS SDK uuid_t 类型污染（Apple 的 uuid_t 是数组不是结构体）。看完整错误链定位泄漏源：

已执行 4 命令
uuid_t 内核定义没问题——是哪来的 Apple typedef 污染？看这次构建错误块的开头（不是尾部）：

已执行 1 命令
完整病理搞清了：musl elf.h → SDK stdint.h → sys/_types/_uuid_t.h 提前把 uuid_t 定义成了 Apple 数组型，跟内核的结构体型冲突。对策：查 Apple 的守卫宏名，用 -D 掐掉它：

已执行 1 命令
守卫宏 _UUID_T 确认，shim 也已是精简版。加 -D_UUID_T 重启：

已执行 2 命令
两条线索都清楚了：全局 -D_UUID_T 会弄坏 fixdep 的 unistd.h；而 file2alias 自己显式包含了 <stdint.h>，macOS 的 stdint.h 必然拖进 Apple 的 uuid_t。精准修复：① shim elf.h 自包含（不拉 stdint）② 只给 file2alias 这一个文件加 -D_UUID_T（kbuild 支持命令行逐文件覆盖）：

已执行 3 命令
变量名可能不带目录（target-stem=file2alias）。验证错误模式并改用短名重试：

已执行 1 命令
机制生效（elf.h 已找到）——只是 per-target 变量名要用短 stem。修正重跑：

已执行 1 命令
手机端 -j2 构建完成了（监视器刚触发）！查它的结果 + Mac 端最新失败原因：

已查阅 1 项，已执行 1 命令
手机端构建成功！（EXIT 0，Image 39.5MB，06:29 出炉）
Mac 交叉编译路径已探到 90%（差一个 file2alias 的 macOS 私有类型冲突），但没必要继续折腾——手机 Image 是全量正确版（含触摸修复、glibc 原生工具链零 hack）。立即进入部署链：

已执行 1 命令
模块就位（7.2.15-s10e-2，458 个 .ko.zst，cp/wwan 都在）。换内核 + 备份/刷 u-boot：

已执行 1 命令
三重校验全过。重启进入新内核 + 新 DT：
```
