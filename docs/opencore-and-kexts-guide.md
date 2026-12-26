# UM780 XTX 的 OpenCore、Kext 与 ACPI 指南

先确认 **哪一层拥有显卡和启动盘**。同一台 Ryzen 7 7840HS 主机上，虚拟机、裸机和 PCIe 直通看到的硬件不同。本文按 2026-12-26 UTC 的公开资料及 Reims 源码编写，未验证整机兼容性。安装介质和许可条件见[资料与工具](resources-and-tools.md)。

| 路线 | 显示器与驱动归属 | 谁维护 EFI |
| --- | --- | --- |
| A · PVE 9 + Reims | 显示器接主机，Linux 的 `amdgpu` 驱动 780M，Mesa RADV 提供 Vulkan，labwc 显示虚拟机窗口 | `reims-ctl` 调用 `reims-util` 创建，通常无需编辑 |
| B1 · 裸机 780M + nullarc | macOS 直接使用 Phoenix 核显。参考机用 eDP，UM780 XTX 所需的外接输出仍有风险 | 自建 OpenCore，另有系统内的实验性图形组件 |
| B2 · OCuLink RX 6600 | 显示器接 RX 6600。裸机由 macOS 直接驱动，PVE 直通时由来宾独占这张卡 | 裸机用本机 EFI，传统 PVE 客户机用与虚拟硬件匹配的 EFI |

## A · PVE 9 + reims-vgpu

### 创建与验收

在 Linux x86-64 上使用[上游配套发行包](https://github.com/steelbrain/reims-vgpu/releases)。这里的 PVE 承担 Linux/KVM 宿主角色。不要将同一组磁盘再注册给 `qm`，也不要把 780M 绑定给 `vfio-pci`。

1. 按[安装要求](https://github.com/steelbrain/reims-vgpu/blob/master/docs/install.md)确认运行内核 ≥ 7.2，本方案选 `proxmox-kernel-7.3`。以实际运行账号执行 `reims-ctl doctor`、`reims-ctl gpus`，确认可访问 KVM、`/dev/udmabuf` 和 780M 的渲染节点。
2. 对新 VM，执行 `reims-ctl create mac --macos tahoe`。`mac` 是示例名称。默认从 Apple 获取 Recovery 并校验。[离线模式](https://github.com/steelbrain/reims-util)会另备完整安装器。`reims-util` 生成含 GPT、FAT32 EFI 分区和 `EFI/OC/config.plist` 的 `opencore.qcow2`，旁边有 `OVMF_CODE.fd`、`OVMF_VARS.fd`。虚拟系统盘和安装介质各自独立。
3. 从本机 labwc 会话运行 `reims-ctl start mac`。安装完成后执行 `reims-ctl eject mac`，再做一次从系统盘冷启动的测试。宿主侧用 `reims-ctl show mac` 确认 GPU，来宾侧用 `system_profiler SPDisplaysDataType` 检查 Metal，并实际测试缩放、窗口动画和视频播放。只显示桌面不足以证明硬件加速。

**关于 AppleParavirtGPU 的版本差异。** 早期 `apple-gfx` 路线上，OpenCore 镜像曾自动带入 `AppleParavirtGPULoader.kext` 等 AppleParavirtGPU 组件。核对的版本 [89d1df9 的旧驱动清单](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/src/opencore.rs#L42-L64) 已把它们列为旧版。该版本使用 [`reims-graphics-pci`](https://github.com/steelbrain/reims-vgpu/blob/master/docs/qemu.md)，[镜像生成代码](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/src/reims_util.rs#L1-L10)按顺序加入 `Graft.kext`、`ReimsGraphics.kext`、`RgfxGate.kext`。可用以下命令在来宾核对实际加载的驱动，再对照宿主的 `reims-ctl --version`。

```sh
kmutil showloaded | grep -Ei 'Graft|ReimsGraphics|RgfxGate|AppleParavirtGPU'
```

新版找不到 AppleParavirtGPU 属正常情况。保留匹配的 QEMU、固件和来宾驱动，不要向 A 注入裸机 AMD 内核补丁、Phx 驱动或主板网卡 Kext。单独运行 `reims-util opencore` 也不会自动得到 `reims-ctl` 额外传入的整套驱动。

### 检查和定制 opencore.qcow2

**先保护原件。** 从 macOS 正常关机，确认 `reims-ctl list` 和 `reims-ctl show mac` 显示已停机，排除挂起、快照写入和自动拉起。仅在私有终端查看输出。根据 `show` 的 `opencore` 行及 VM 目录下 `vm.toml` 的 `[q35]` 找出实际镜像、固件和变量文件。默认注册表为 `~/.config/reims-ctl/vms.toml`，默认 VM 根目录为 `~/.local/share/reims-ctl/vms/`。XDG、`REIMS_CTL_CONFIG_DIR`、`REIMS_CTL_DATA_DIR` 和单台 VM 的设置都可能改变路径。停机备份整个 VM 目录、目录外引用的磁盘及注册信息，验证备份可读。不要从运行中的 VM 复制磁盘。

**第一步，检查镜像结构。** 在有 [qemu-img](https://www.qemu.org/docs/master/tools/qemu-img.html) 和 [guestfish](https://libguestfs.org/guestfish.1.html) 的 Linux 维护环境操作。可在另一台离线机器处理冷备副本，避免替换 PVE 的 QEMU 软件包。下例在同一 Bash 会话中分段执行。先将 `OC_SRC` 设为已核实的可信镜像绝对路径，`PRIVATE_DIR` 设为仓库外仅本人可访问的已有目录。任何一步失败即停止。

```bash
umask 077
: "${OC_SRC:?请先指定 OpenCore 镜像}" "${PRIVATE_DIR:?请先指定私有工作目录}"
qemu-img info --backing-chain "$OC_SRC"
```

仅当它是**独立的 qcow2**、无 backing file、无内部快照、未参与外部快照链时继续。若是 raw、自定义分区或快照链，先确认其专用备份与恢复方式，不能靠改后缀转换。

```bash
WORK=$(mktemp -d "$PRIVATE_DIR/oc-check.XXXXXXXX") &&
cp --reflink=auto -- "$OC_SRC" "$WORK/test.qcow2" &&
qemu-img check -f qcow2 "$WORK/test.qcow2" &&
guestfish --ro --format=qcow2 -a "$WORK/test.qcow2" run : list-filesystems
```

**第二步，只读提取。** 根据上一条输出，把 `ESP` 设为实际 FAT32 分区设备名（仅用 guestfish 内部的设备路径）。下例用 `is-file` 确认文件存在后才提取，只输出字段检查结果。若没有输出或出现 `CHECK`，先核实分区与字段类型，不要写回。

```bash
: "${WORK:?先完成镜像检查}" "${ESP:?先确认 guestfish 列出的 EFI 分区}" &&
test "$(guestfish --ro --format=qcow2 -a "$WORK/test.qcow2" -m "$ESP" \
  is-file /EFI/OC/config.plist)" = true &&
guestfish --ro --format=qcow2 -a "$WORK/test.qcow2" -m "$ESP" \
  download /EFI/OC/config.plist "$WORK/original.plist" &&
python3 - "$WORK/original.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as file:
    config = plistlib.load(file)
generic = config["PlatformInfo"]["Generic"]
for key in ("SystemProductName", "SystemSerialNumber", "MLB", "SystemUUID"):
    value = generic.get(key)
    print(key, "OK" if isinstance(value, str) and value.strip() else "CHECK")
rom = generic.get("ROM")
print("ROM", "OK" if isinstance(rom, bytes) and len(rom) == 6 else "CHECK")
print("NVRAM/Add", "OK" if isinstance(config.get("NVRAM", {}).get("Add"), dict) else "CHECK")
PY
```

**第三步，只编辑副本。** 将 `original.plist` 复制为同一私有目录内的 `candidate.plist`，用 [ProperTree](https://github.com/corpnewt/ProperTree) 修改，保持 XML plist 格式。不要对只有 plist 的临时目录执行 OC Snapshot，否则会清掉未复制的驱动条目。

- **SMBIOS** 留意 `PlatformInfo → Generic` 下的机型、`SystemSerialNumber`、`MLB`、`SystemUUID` 和 6 字节 Data 类型的 `ROM`。已有 VM 优先保留整组身份。新建独立身份才在本机使用 [GenSMBIOS](https://github.com/corpnewt/GenSMBIOS) 等工具，检查机型是否支持目标系统。不要复用公开 EFI、他人设备或同时在线的克隆身份。Reims 初建时会把虚拟网卡地址用作 ROM。
- **NVRAM** 的初始设置在 `NVRAM → Add`，已经写入的运行时变量保存在 `OVMF_VARS.fd`。按[OpenCore 配置规范](https://github.com/acidanthera/OpenCorePkg/blob/master/Docs/Configuration.pdf)和对应版本的发行包文档核对变量命名空间和数据类型。例如需要诊断启动过程，可在原 `boot-args` 中临时追加 `-v`，保留其他参数，测试后恢复。需要替换旧值时，只在相应 `Delete` 列表列出目标键，并在 `Add` 提供新值。不要删除整个变量文件或清空全部 NVRAM。
- **iServices** 先按 [Dortania 排查指南](https://dortania.github.io/OpenCore-Post-Install/universal/iservices.html)检查时间、网络、`en0`、`built-in`、身份一致性及重启后的 NVRAM 持久性。已有账号先在私有设备上处理登出与备份。避免轮换身份反复登录，服务可用性由 Apple 决定。

**第四步，验证后写回测试镜像。** 使用与镜像内 OpenCore 版本匹配的 `ocvalidate`，先检查导出的原配置，再检查候选配置。下列命令只修改 `test.qcow2`。完成后重新提取、逐字节比较并复查容器。

```bash
: "${WORK:?请先提取原配置}" "${ESP:?请先确认 EFI 分区}" &&
ocvalidate "$WORK/original.plist" &&
ocvalidate "$WORK/candidate.plist" &&
guestfish --rw --format=qcow2 -a "$WORK/test.qcow2" -m "$ESP" \
  upload "$WORK/candidate.plist" /EFI/OC/config.plist : sync &&
guestfish --ro --format=qcow2 -a "$WORK/test.qcow2" -m "$ESP" \
  download /EFI/OC/config.plist "$WORK/verified.plist" &&
cmp -s "$WORK/candidate.plist" "$WORK/verified.plist" &&
qemu-img check -f qcow2 "$WORK/test.qcow2"
```

确认所有命令成功。再次核对停机状态和备份，保持原属主及权限，把测试镜像放到原文件同一文件系统的临时路径，再通过原子重命名替换。首次启动先离线核对引导、显卡和 NVRAM，复查一次冷启动。失败时停机恢复成套的镜像、变量文件和配置，涉及系统盘变化时恢复同一时间点的冷备。

**升级会影响手改内容。** [`update-opencore` 的实现说明](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/src/cli.rs#L905-L935)指出，自动更新驱动或切换显示后端可能重建镜像。手动执行 `reims-ctl update-opencore mac` 会重新生成，保留机型身份与 OVMF 变量，但不会为你保留目录中的旧镜像或其他任意修改。私下记录改动，每次升级先备份，后复核。

## B · 自建 OpenCore，按设备归属选择组件

下表以 UM780 XTX 裸机为基准。**仅直通 RX 6600 的来宾只配置它实际可见的设备。** 除非将对应控制器也安全直通，否则 WD SN750、双网口、AX210、主板 ACPI 和 ALC256 均由宿主机管理。进入来宾的是虚拟磁盘、虚拟网卡及虚拟固件提供的 ACPI 表。

### 核对硬件

| 预期设备 | 检查方法与误区 |
| --- | --- |
| Ryzen 7 7840HS · Zen 4 | 用 `lscpu` 核对启用的核心与线程。标准配置为 8 核 16 线程。虚拟机要单独核对其 CPU 型号与每插槽核心数。 |
| Radeon 780M · `1002:15bf` | 用 `lspci -nnk -d 1002:15bf` 看 PCI ID 与当前驱动。显卡识别、Metal 计算、桌面合成、外接显示是四项不同的验收。 |
| AMD HDA · `1022:15e3`，预期 Realtek ALC256 | PCI ID 标识控制器。用 `grep -h '^Codec:' /proc/asound/card*/codec*` 或硬件报告另确认编解码器。显卡的数字音频是另一设备。 |
| 双 Realtek RTL8125 · `10ec:8125` | 用 `lspci -nnk -d 10ec:8125` 确认两项独立设备及修订版，逐口测试协商速率、DHCP 和唤醒。 |
| Intel AX210 · `8086:2725` | Wi-Fi 在 PCIe，蓝牙走内部 USB。用 `lspci -nnk -d 8086:2725` 和 `lsusb` 分开确认。 |
| WD Black SN750 | 用 `lsblk -d -o NAME,MODEL,SIZE,TRAN` 核对具体型号与容量，先查挂载关系。接入 OCuLink 转接板前确认占用的 M.2 插槽，保护原有启动盘。 |

### 基础引导与 AMD 补丁

1. 从 [OpenCorePkg 发行包](https://github.com/acidanthera/OpenCorePkg/releases) 取同版 `X64/EFI`、`Docs/Sample.plist`、`Docs/Configuration.pdf` 和 [ocvalidate](https://github.com/acidanthera/OpenCorePkg/blob/master/Utilities/ocvalidate/README.md)。在独立 FAT32 测试盘建立 `EFI/BOOT/BOOTx64.efi`、`EFI/OC/OpenCore.efi` 与 `EFI/OC/config.plist`。保留原有可启动 EFI。UEFI 驱动从 `OpenRuntime.efi` 和一个 HFS+ 驱动起步，可选 [HfsPlus.efi](https://github.com/acidanthera/OcBinaryData/blob/master/Drivers/HfsPlus.efi) 或发行包中的 `OpenHfsPlus.efi`，二选一。
2. 参考 [Dortania Zen 指南](https://dortania.github.io/OpenCore-Install-Guide/AMD/zen.html)，把本机所需的 AML、UEFI 驱动、Kext 分别登记到 `ACPI → Add`、`UEFI → Drivers`、`Kernel → Add`。按目标系统选择支持的 SMBIOS，确认 `PlatformInfo → Generic` 中身份唯一。Tahoe 的机型范围较窄，先核对[支持表和升级注意事项](https://dortania.github.io/OpenCore-Install-Guide/extras/tahoe.html)。
3. **只在 macOS 实际看到 AMD CPU 时**，按 [AMD-OSX/AMD_Vanilla](https://github.com/AMD-OSX/AMD_Vanilla) 合入相同修订的 [patches.plist](https://github.com/AMD-OSX/AMD_Vanilla/blob/master/patches.plist) 至 `Kernel → Patch`。打开 `Kernel → Quirks → ProvideCurrentCpuInfo`，核对 Zen 4 的 `IOPCIFamily` 补丁已启用。当前四条 `algrey - Force cpuid_cores_per_package` 仅改 `Replace` 中的核心数字节。原生 8 核用十六进制 `08`，不要填线程数。保留各条指令长度、其余字节和 Darwin 范围。AMD CPU 直通按来宾每插槽核心数重算。呈现 Intel CPU 的 VM 跳过这组补丁。
4. 保持当前版本的默认 PAT 方案，避免同时启用互斥替代项。将 Sequoia 15（Darwin 24.x）和 Tahoe 26（Darwin 25.x）的系统专用条目通过 `MinKernel`、`MaxKernel` 隔开。不要只凭文件名认定插件兼容。先用同版 `ocvalidate` 核对，再从测试盘冷启动。

| 组件与上游 | 放置及适用条件 |
| --- | --- |
| [Lilu](https://github.com/acidanthera/Lilu) | 放在依赖它的插件之前。[变更记录](https://github.com/acidanthera/Lilu/blob/master/Changelog.md)中 1.7.1 加入 macOS 26 常规加载，1.7.2 修正 26 上的 AMDSupport 卡死与崩溃。Tahoe 选包含该修复的正式版本。 |
| [VirtualSMC](https://github.com/acidanthera/VirtualSMC) | 裸机模拟 SMC，置于 Lilu 后。迷你机无需照搬笔记本电池插件。QEMU 已提供 SMC 时避免重复模拟。 |
| [AppleMCEReporterDisabler](https://github.com/dortania/OpenCore-Legacy-Patcher/blob/main/payloads/Kexts/Misc/AppleMCEReporterDisabler-v1.0.0.zip) | [Dortania 清单](https://dortania.github.io/OpenCore-Install-Guide/ktext.html)列为 AMD 系统 macOS 12.3 起所需，避免 AppleIntelMCEReporter 引发 panic。链接是 Dortania 维护的载荷。 |
| [RestrictEvents](https://github.com/acidanthera/RestrictEvents) | Lilu 插件，按需处理 CPU 显示名称或更新行为。nullarc 的参考清单列入此项，裸机其他路线按实际问题选用。不要盲加更新相关参数。 |
| [NVMeFix](https://github.com/acidanthera/NVMeFix) | Lilu 插件。SN750 先测原生识别、长时间读写、待机与唤醒。遇到电源管理或超时问题再对比启用前后行为。虚拟 NVMe 无需按宿主盘型号装驱动。 |

### B1 · 780M 的 nullarc 实验路线

**先确认有恢复画面的办法。** [上游安装说明](https://github.com/luuumi-dev/nullarc/blob/main/docs/INSTALL.md)列出的验证组合是 Firebat U6C 与 Tahoe 26.6.2。[已知问题 B-11](https://github.com/luuumi-dev/nullarc/blob/main/KNOWN_ISSUES.md)记录了外接显示限制。不能将内置 eDP 的演示外推为 UM780 XTX 的 HDMI、DP 或 USB-C 均可用。只依赖机身外接口时，优先使用 A，或先准备 B2 和独立可启动的回退盘。

- 从同一组 [nullarc Releases](https://github.com/luuumi-dev/nullarc/releases) 获取组件，核读[参考 Kext 清单](https://github.com/luuumi-dev/nullarc/blob/main/hardware/REQUIRED_KEXTS.md)。`PhxBringup.kext` 进入 `EFI/OC/Kexts`，在 Lilu、VirtualSMC 之后启用。Tahoe 说明给出 `MinKernel=25.0.0`。先运行 `ioreg -l | grep phx-build` 检查属性。这只表明引导组件加载。
- `PhxAccel.kext` 由项目安装器装到 `/Library/Extensions` 并纳入辅助内核集合。配套 `NVMTLDriver.bundle`、Mesa RADV 用户态组件和 `phxboot` 服务另行安装。不要把 PhxAccel 再注入 EFI。WhateverGreen 不会给 780M 增加 RDNA 3 驱动。
- [AMFIPass](https://github.com/dortania/OpenCore-Legacy-Patcher/blob/main/payloads/Kexts/Acidanthera/AMFIPass-v1.4.1-RELEASE.zip) 是上游实验配置涉及的 Lilu 插件，链接指向 Dortania 的发行载荷。该方案还涉及降低 AMFI、SIP 和 Apple Secure Boot 保护，可能影响签名检查、受保护视频与更新。AMFIPass 无法消除这些风险。只在可回退的测试系统按匹配版本的说明评估，勿把参数复制到 A 或 RX 6600 配置。
- [SSDT-ALIB.aml](https://github.com/luuumi-dev/nullarc/blob/main/hardware/acpi/SSDT-ALIB.aml) 的[源码](https://github.com/luuumi-dev/nullarc/blob/main/hardware/acpi/SSDT-ALIB.dsl)针对 Firebat 的 USB-C 电源事件。仅当复现 `AE_AML_NO_RETURN_VALUE`、本机 DSDT 存在相同的双参数 `\_SB.ALIB` 方法且调用路径吻合时才评估。它依赖原方法改名为 `XLIB`。先限定表和匹配范围，核对命中次数及名称冲突，再把定制后的 AML 与对应 `ACPI → Patch` 配对测试。无证据时两项都不启用。
- 验收时分开记录外接输出、Metal、窗口合成及冷启动。检查 `/var/log/phxboot.log`，移动窗口时观察 `sysctl debug.nvaccel_iop_ok` 是否增长。黑屏或反复重启时用备用 EFI 禁用 PhxBringup，按同版上游卸载流程撤回系统组件及实验配置，再恢复原安全设置。

### B2 · OCuLink RX 6600 裸机使用或 PVE 直通

1. 关机断电后连接转接板、独显电源与显示器，先确认 PCIe 枚举。按 [Navi 23 支持表](https://dortania.github.io/GPU-Buyers-Guide/modern-gpus/amd-gpu.html)，RX 6600 常见 `1002:73ff`，驱动支持始于 Monterey 12.1。具体板卡、固件和机型仍要验证。
2. 裸机直接使用 RX 6600 时，无需 VFIO。PVE 直通则按[官方手册](https://github.com/proxmox/pve-docs/blob/master/qm-pci-passthrough.adoc)确认 IOMMU、隔离组、Q35 和 OVMF，检查显卡与随卡音频功能，保留 780M 给宿主。若同组含系统盘、管理网卡或其他主机必需设备，停止直通。不要隔离整组或强行拆组。独显交给来宾后，宿主不可再为 RADV 选择该卡。
3. 从 [WhateverGreen](https://github.com/acidanthera/WhateverGreen) 的适配版本与 Lilu 开始评估，常见 Navi 黑屏可单独测试 `agdpmod=pikera`。它依赖 WhateverGreen。Tahoe 若在 AMD 连接器补丁处 panic，先更新 Lilu 和插件，再用去掉 WhateverGreen 及其参数的备用 EFI 对照。保持 PhxBringup、PhxAccel 和 nullarc 服务停用。确认显示器接在独显上，分别测试数字音频、冷启动与来宾再次开机后能否恢复画面。

### 网络、音频与 USB

| 设备 | 组件与版本边界 | 验收重点 |
| --- | --- | --- |
| 双 RTL8125 | [LucyRTL8125Ethernet](https://github.com/Mieze/LucyRTL8125Ethernet) 或同一作者的 [RTL812xLucy](https://github.com/Mieze/RTL812xLucy)。按芯片修订版选一种，两口通常共用一份 Kext。 | 先用有线完成 Recovery。逐个插拔网线，检查两个接口能独立工作，确认主接口枚举稳定。 |
| AX210 Wi-Fi | [OpenIntelWireless/itlwm](https://github.com/OpenIntelWireless/itlwm/releases) 的传统 `itlwm.kext` 配 [HeliPort](https://github.com/OpenIntelWireless/HeliPort)。原生菜单路径使用匹配系统的 `AirportItlwm`，不可与前者同载。 | 先核查发布说明。不要把 Sonoma 的原生构建套到 Sequoia 或 Tahoe。 |
| AX210 的 Sequoia / Tahoe 分支 | 社区分支 [laobamac/itlwm](https://github.com/laobamac/itlwm) 将 `AirportItlwm-Sequoia` 限于 15.2 起的 Darwin `24.2.0–24.99.99`，`AirportItlwm-Tahoe` 限于 `25.x`。作者指向下游 [ForbiddenItlwm](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/INSTALL.md)，须再核对具体构建。 | 保留可用有线入口。分别测试扫描、连接、唤醒与蓝牙共存。Wi-Fi 能联网不能证明 AirDrop 可用。 |
| AX210 蓝牙 | [IntelBluetoothFirmware](https://github.com/OpenIntelWireless/IntelBluetoothFirmware) 与同版本的 `IntelBTPatcher`，配 [BrcmPatchRAM 中的 BlueToolFixup](https://github.com/acidanthera/BrcmPatchRAM)。Monterey 起不加载旧 `IntelBluetoothInjector`。Tahoe 可比较[社区维护的 2.5.x 分支](https://github.com/lshbluesky/IntelBluetoothFirmware/releases)。 | 映射内部 USB 后再测试配对与重连。使用下游 `BTLEAdvFixup` 时按其说明排除与 IntelBTPatcher 的重复挂钩。 |
| ALC256 模拟音频 | [AppleALC](https://github.com/acidanthera/AppleALC) 在 Lilu 后加载。Sequoia 按 [ALC256 布局资源](https://github.com/acidanthera/AppleALC/blob/master/Resources/ALC256/Info.plist)逐项试 `alcid`，验证后只保留一种注入方式。 | Tahoe 已[移除 AppleHDA](https://dortania.github.io/OpenCore-Install-Guide/extras/tahoe.html)，单装 AppleALC 无法恢复模拟口。先试 USB 声卡或显卡 HDMI/DP 音频。不要套用参考笔记本的布局号。 |
| USB 与 ACPI | 用 [USBToolBox 工具](https://github.com/USBToolBox/tool) 实测，常规模式先加载 [USBToolBox.kext](https://github.com/USBToolBox/kext) 再加载本机生成的 `UTBMap.kext`。选择原生映射时按工具说明移除重复注入。 | 每个 XHCI 控制器控制在 15 个逻辑端口内，核对 USB 2/3 配对、Type-C 正反插和内部蓝牙。完成后保持 `XhciPortLimit=false`。 |

按 [Dortania ACPI 指南](https://dortania.github.io/Getting-Started-With-ACPI/)核对本机 DSDT，按需生成 `SSDT-EC-USBX`，避免重复定义 EC。`SSDT-CPUR` 针对特定 B550/A520 主板，不要因为是 Ryzen 就加入。迷你机也无需照搬参考笔记本的电池、触控板或内屏亮度补丁。

**收尾验收** 从测试盘连续冷启动，依次检查启动盘、图形、网口、蓝牙、音频、USB 和睡眠唤醒。每次只改一组组件，记录 OpenCore、Kext、补丁修订及 macOS 构建号。通过后再迁移到目标 EFI，保留上一套可启动介质。对外仅分享脱敏结论。
