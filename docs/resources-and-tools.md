# UM780 XTX 的 macOS 资料与工具（2025–2026）

核查日期为 2026-12-26 UTC。下列链接指向厂商、项目维护者或明确标注的社区资料。核查范围包括公开网页、源码和命令说明，未在这台主机上做安装测试。

**先选显示路线。** 想用机身视频接口、保留 PVE 和 780M，先看 A。想研究裸机核显或已有独显，先看 B 的显示限制。具体 EFI、驱动及回退步骤见 [OpenCore 与 Kext 指南](opencore-and-kexts-guide.md)。

[Apple 的 macOS Tahoe 许可协议](https://www.apple.com/legal/sla/docs/macOSTahoe.pdf)将常规安装及虚拟化授权限定于符合条件的 Apple 品牌设备。UM780 XTX 超出该范围。获取官方安装文件不会改变许可条件。

## 教程与一手资料

| 要解决的问题 | 优先阅读 | 如何使用 |
| --- | --- | --- |
| 核实机型与扩展接口 | [MINISFORUM UM780 XTX](https://www.minisforum.com/products/elitemini-um780-xtx) · [厂商支持中心](https://support.minisforum.com/pages/product-info?lang=en) · [AMD Ryzen 7 7840HS](https://www.amd.com/en/products/processors/laptop/ryzen/7000-series/amd-ryzen-7-7840hs.html) | 对照 Phoenix、8 核 16 线程、Radeon 780M 和 OCuLink。按实际板型核对 BIOS、转接板与 M.2 占用，再检查存储盘位。 |
| A · 选 PVE 内核 | [PVE 9.0 发布说明（2025）](https://www.proxmox.com/en/about/company-details/press-releases/proxmox-virtual-environment-9-0) · [官方 7.3 可选内核公告（2026）](https://forum.proxmox.com/threads/opt-in-linux-7-3-kernel-for-proxmox-ve-9-available.187665/) | PVE 9 基于 Debian 13。确认仓库有 `proxmox-kernel-7.3` 候选版本，并用 `uname -r` 检查实际启动的内核。 |
| A · 创建和运行虚拟机 | [steelbrain/reims-vgpu](https://github.com/steelbrain/reims-vgpu) · [安装前提](https://github.com/steelbrain/reims-vgpu/blob/master/docs/install.md) · [创建、安装和快捷键](https://github.com/steelbrain/reims-vgpu/blob/master/docs/using-reims-ctl.md) · [已知问题](https://github.com/steelbrain/reims-vgpu/blob/master/docs/known-issues.md) | 上游报告 Linux + 780M 跑过 macOS 26。先核实 Linux ≥ 7.2、KVM、`udmabuf` 与 Vulkan。此处由 `reims-ctl` 管理自带 QEMU，PVE 的 `qm list` 不会列出该实例。 |
| A · 本机显示与快捷键 | [Mesa RADV](https://docs.mesa3d.org/drivers/radv.html) · [Debian 13 的 labwc 配置](https://manpages.debian.org/trixie/labwc/labwc-config.5.en.html) · [labwc 动作](https://manpages.debian.org/trixie/labwc/labwc-actions.5.en.html) | 先查 Vulkan 实际使用的 GPU，再查 Wayland 会话。区分虚拟机窗口释放键盘与合成器暂停快捷键。 |
| B · 裸机 780M 实验 | [luuumi-dev/nullarc](https://github.com/luuumi-dev/nullarc) · [安装说明](https://github.com/luuumi-dev/nullarc/blob/main/docs/INSTALL.md) · [已知问题 B-11](https://github.com/luuumi-dev/nullarc/blob/main/KNOWN_ISSUES.md) · [7840HS 同 PCI ID 故障记录](https://github.com/luuumi-dev/nullarc/issues/47) | 参考机是 Firebat U6C，演示用内置 eDP 屏。HDMI 和 Type-C DP 的外接输出仍在开发。相同的 `1002:15bf` 不能证明这台迷你机可出图。 |
| B · 自建 EFI | [Dortania 安装指南](https://dortania.github.io/OpenCore-Install-Guide/) · [AMD Zen 配置](https://dortania.github.io/OpenCore-Install-Guide/AMD/zen.html) · [AMD-OSX 内核补丁](https://github.com/AMD-OSX/AMD_Vanilla) · [Tahoe 变更](https://dortania.github.io/OpenCore-Install-Guide/extras/tahoe.html) | 用指南理解结构，以当前补丁说明核对 Zen 4、核心数和 Darwin 版本，再确认音频、无线与显卡支持。 |
| B · RX 6600 与 PCIe 直通 | [Dortania 的 Navi 23 支持表](https://dortania.github.io/GPU-Buyers-Guide/modern-gpus/amd-gpu.html) · [Proxmox PCI 直通手册](https://github.com/proxmox/pve-docs/blob/master/qm-pci-passthrough.adoc) | 裸机外接显卡直接由 macOS 使用。PVE 直通还要查 IOMMU 分组、GPU 音频功能和主机保留的显示设备。 |
| 对照传统 Proxmox macOS 流程 | [ComputingForGeeks 的 PVE 9.2 + Tahoe 教程（2026）](https://computingforgeeks.com/how-to-run-macos-on-proxmox-ve/) | 社区实操，适合了解 `qm`、OVMF、磁盘及重启阶段。安装介质仅按下节从 Apple 获取。不要把教程的 QEMU 参数或 EFI 套进 A。 |

## 社区 Agent Skills 检索

在 GitHub 仓库、代码搜索与公开 Web 索引中组合检索 `Hackintosh`、`OpenCore`、`Proxmox`、`SKILL.md`、`reims-vgpu`、`UM780 XTX`、`780M`、`labwc` 和 `proxmox-kernel-7.3`，逐一核读下列技能的入口文件。

**找到能生成 Reims 启动器的通用技能。** 截至核查日，未找到专门覆盖 UM780 XTX、PVE 9 可选内核、780M RADV 选卡和 labwc 本机输出这一整套流程的公开技能。公开检索不覆盖私有或未被索引的仓库。

| 已核实的技能入口 | 可复用的内容 | 使用范围 |
| --- | --- | --- |
| [momochisoundpost / hackintosh-vm-builder](https://github.com/momochisoundpost/hackintosh-agent-skills/blob/main/skills/hackintosh-vm-builder/SKILL.md) | 最接近本场景。区分 VFIO、Reims 和基础显示，生成 QEMU、Proxmox 等启动材料，Reims 分支交给 `reims-util` 管理 EFI。 | 它把 Linux KVM 的 Reims 路径和传统 Proxmox 构建分开。未包含本机型的 7.3、RADV 与 tty1 会话验收。 |
| [joshfng / opencore-expert](https://github.com/joshfng/skills/blob/main/skills/hardware/opencore-expert/SKILL.md) | 按 Dortania 指南排查 `config.plist`、ACPI、USB、SMBIOS 和启动问题。 | 用于自建 EFI，先核对引用的文档及对应的 OpenCore 版本。 |
| [kevwillow / proxmox-manager-agent](https://github.com/kevwillow/proxmox-manager-agent-skill/blob/main/SKILL.md) | PVE 9 运维、存储、备份与原生 VM 生命周期。 | `qm`、`vzdump` 与 PVE API 只管理各自登记的资源。独立 Reims VM 要另做冷备。 |

[Reims 自带的 MCP 服务](https://github.com/steelbrain/reims-vgpu/blob/master/docs/mcp-server.md)向代理提供来宾屏幕与输入控制，属于运行时接口。部署诊断使用本仓库的 [um780-xtx-hackintosh](../skills/um780-xtx-hackintosh/SKILL.md)。阅读其他技能时，先检查其脚本和权限范围，勿直接授予主机管理权限。

## 仅从 Apple 获取 macOS 安装介质

下载工具和系统文件的来源分开核对。下列开源工具只用来查询 Apple 目录、下载和整理 Apple 提供的文件。选用默认 Apple 目录，检查最终下载地址与签名。可对照 [Apple 网络服务清单](https://support.apple.com/zh-cn/101555) 中的 `swcdn.apple.com`、`swdist.apple.com`、`updates.cdn-apple.com` 等服务。目录会轮换，优先用实时查询，避免保存过期的包直链。

### UM780 XTX 上的 x86-64 虚拟机

以运行 VM 的普通账号操作，先用 `reims-ctl list` 确认名称未占用。下面两种创建方式任选其一。`mac` 是示例名称，图形界面就绪后再运行 `reims-ctl start mac`。

- **在线 Recovery** 用 `reims-ctl create mac --macos tahoe`。约 1 GB 的恢复环境由 [reims-util](https://github.com/steelbrain/reims-util) 向 Apple 获取并校验，进入恢复环境后选择重新安装，来宾需能联网下载余下内容。
- **先下载再离线安装** 用 `reims-util offline-installer list` 核对 Apple 当前提供的版本，再执行 `reims-ctl create mac --macos tahoe --offline --network false`。要固定小版本，将 `tahoe` 换成目录中仍提供的版本号。宿主机首次准备仍需网络及约 13–20 GB 的安装介质空间。在 Recovery 的终端运行 `sh /Volumes/Installer/install-macos.sh`。`--network false` 单独控制来宾网络，装好后用 `reims-ctl set mac --network true` 恢复。

确认虚拟系统盘可独立启动后，执行 `reims-ctl eject mac`，下次启动生效。不要抹掉 OpenCore、安装介质或宿主机物理盘。

### 手动下载与介质格式

| 目标 | 获取入口 | 注意事项 |
| --- | --- | --- |
| Intel Mac 的恢复环境 | [OpenCorePkg 的 macrecovery.py](https://github.com/acidanthera/OpenCorePkg/blob/master/Utilities/macrecovery/macrecovery.py) · [Dortania Linux 制作指南](https://github.com/dortania/OpenCore-Install-Guide/blob/master/installer-guide/linux-install.md) | 用发行包中 `Utilities/macrecovery` 的脚本，按目标系统选上游参数。保留成对的 `BaseSystem` 或 `RecoveryImage` 文件（`.dmg` 与 `.chunklist`），置于 `com.apple.recovery.boot`。恢复环境还需联网。 |
| 完整安装器应用 | [Apple 下载说明](https://support.apple.com/zh-cn/102662) · [Apple 制作启动盘说明](https://support.apple.com/zh-cn/101578) | 在兼容 Mac 上先用 `softwareupdate --list-full-installers`，再用 `softwareupdate --fetch-full-installer --full-installer-version "$VERSION"`。将 `VERSION` 设为列表中的完整版本号。制作启动盘会擦除所选目标。 |
| Apple 原始 `InstallAssistant.pkg` | [corpnewt/gibMacOS](https://github.com/corpnewt/gibMacOS) | 按 Apple 软件更新目录中的产品与构建号选择完整安装包。macOS 上用 `pkgutil --check-signature InstallAssistant.pkg` 检查 Apple 签名链，安装后在“应用程序”中找到安装器。Big Sur 及以后版本不能依赖 Windows 版 MakeInstall 制作恢复盘。`.pkg` 不能直接挂成可引导光盘。 |
| 在 Mac 上查询安装器或恢复固件 | [ninxsoft/mist-cli](https://github.com/ninxsoft/mist-cli) | 用 `mist list installer` 与 `mist list firmware` 分开查询。只选 Apple 来源。工具本地再封装的包与 Apple 原始签名包要分开保存。 |
| Apple 芯片 Mac 的 `.ipsw` | [Apple 的 VZMacOSRestoreImage](https://developer.apple.com/documentation/virtualization/vzmacosrestoreimage) · [Apple 虚拟化示例](https://developer.apple.com/documentation/virtualization/running-macos-in-a-virtual-machine-on-apple-silicon) | 供 arm64 恢复流程使用。UM780 的 x86-64 KVM 路线用上面的 Recovery 或离线安装器。`--ipsw` 在 x86-64 主机上会改走较慢的 ARM CPU 模拟。 |

## EFI 与装机后工具

按问题选装。A 路线先用 `reims-ctl doctor`、`gpus`、`show` 及系统自带工具确认故障所在层。

| 工具 | 最适合做什么 |
| --- | --- |
| [ProperTree](https://github.com/corpnewt/ProperTree) | 跨平台编辑 plist，按 EFI 目录做 OC Snapshot。复查加载顺序、启用状态和版本范围。 |
| [GenSMBIOS](https://github.com/corpnewt/GenSMBIOS) | 为自建 EFI 在本地生成独立的机型身份。对已有 Reims VM 优先保存其原身份。输出仅限私有备份。 |
| [OCAuxiliaryTools](https://github.com/ic005k/OCAuxiliaryTools) | 图形化比较 OpenCore 配置与升级差异。对副本操作，并用[同版 ocvalidate](https://github.com/acidanthera/OpenCorePkg/releases)复核。 |
| [Hackintool](https://github.com/benbaker76/Hackintool) | 在 macOS 中查看 PCI、USB 和图形设备，辅助识别物理设备与虚拟设备。 |
| [MountEFI](https://github.com/corpnewt/MountEFI) | 挂载已识别磁盘的 EFI 分区。先核对目标磁盘，运行中的虚拟盘不要在宿主机上再次挂载。 |
| [IORegistryExplorer](https://developer.apple.com/xcode/resources/) | 在 Apple Developer 的 Additional Tools for Xcode 中查找，下载需登录。检查设备树、驱动匹配与 `built-in` 属性，终端可用 `ioreg`。 |
| [USBToolBox](https://github.com/USBToolBox/tool) | 为本机主板建立 USB 端口映射，区分内部蓝牙与机身接口。 |
| [BetterDisplay](https://github.com/waydabber/BetterDisplay) | 管理缩放、HiDPI 和显示器布局。先确认显卡已有输出和加速。 |
| [Karabiner-Elements](https://github.com/pqrs-org/Karabiner-Elements) | 在来宾内调整修饰键与快捷键。若按键被宿主机截获，先解决 labwc 或虚拟机窗口的键盘捕获。 |

公开求助时只保留设备型号、PCI ID、软件版本、错误摘要和已尝试的步骤。不要上传完整 EFI、VM 配置、IORegistry 导出、诊断压缩包或未经审查的屏幕截图。
