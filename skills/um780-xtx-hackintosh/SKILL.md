---
name: um780-xtx-hackintosh
description: 在 Minisforum UM780 XTX（Ryzen 7 7840HS、Radeon 780M）上诊断、部署和维护 PVE 9 + reims-vgpu 的 x86-64 macOS 虚拟机及 labwc 本机输出。适用于 proxmox-kernel-7.3、udmabuf、RADV 选卡、llvmpipe 回退、Wayland 黑屏和键盘捕获问题。
---

# UM780 XTX 上的 Reims 本机显示

先分清目标。这里由 Linux 的 `amdgpu` 保留 780M 与机身视频接口，Mesa RADV 提供 Vulkan，`reims-ctl` 管理自带的 QEMU，labwc 在本机显示窗口。`qm`、PVE WebUI、HA 和 `vzdump` 不会自动管理这个用户级实例。若目标是裸机 nullarc 或 RX 6600 独占直通，转查[路线与 EFI 指南](../../docs/opencore-and-kexts-guide.md)，跳过本流程。

## 确认范围与现场

- 分清用户要的是方案、只读诊断还是实际部署。只在获准的目标环境执行命令。开发机上的文件检查不能代替 PVE、物理屏幕和来宾验收。没有目标访问权限时，给出最少的待查项，不自行建立远程连接。
- 确认 [Apple 的许可条件](https://www.apple.com/legal/sla/docs/macOSTahoe.pdf)。标准授权限于符合条件的 Apple 品牌设备。安装介质只通过 Apple 服务获取。
- 先确认现有 VM、路由与管理入口、启动盘、挂载点、剩余空间和备用控制台。涉及宿主重启、自动登录、停机或覆盖配置时核实授权及回退手段。保留现有管理网络、正常启动的旧内核和其他 VM。
- 用同一个专用普通账号运行 Reims 与 labwc。确认 `REIMS_USER`、`REIMS_HOME`、`REIMS_DIR`、`VM_NAME` 的实际值，跨会话保持一致。不要依赖管理员的 HOME、PATH、图形环境或 VM 注册表。

## 先做诊断

在目标宿主检查系统和设备。`REIMS_HOME` 未创建时检查其已存在的父目录，确认确实落在预期的挂载点。没有安装某个工具时记录缺项。

```sh
pveversion
uname -m
uname -r
grep -E '^(ID|VERSION_ID|VERSION_CODENAME)=' /etc/os-release
grep -qw svm /proc/cpuinfo && echo SVM
apt-cache policy proxmox-kernel-7.3
lspci -nnk -d 1002:15bf
ls -l /dev/kvm /dev/udmabuf /dev/dri/renderD* /dev/dri/by-path/
free -h
```

切到实际运行账号的新登录会话，核对组权限和真实 GPU。仅在已安装 Reims 且允许读取该实例时执行最后四行。升级后首次运行 CLI 可能迁移旧 VM 配置。只读任务遇到待迁移的配置就跳过这四行，部署前先冷备。

```sh
id -Gn
findmnt -T "$HOME" -o TARGET,FSTYPE,OPTIONS
df -h "$HOME"
for node in /dev/kvm /dev/udmabuf /dev/dri/renderD*
do
    if test -c "$node" && test -r "$node" && test -w "$node"
    then printf 'OK %s\n' "$node"
    else printf 'CHECK %s\n' "$node"
    fi
done
vulkaninfo --summary | grep -Ei 'deviceName|deviceType|driverName|vendorID|deviceID'
reims-ctl --version
reims-ctl doctor
reims-ctl gpus
reims-ctl list --json
```

按以下条件判断能否启动。只保留脱敏结论，不回贴原始注册表、网络地址、账号、设备身份、完整日志或截图。

1. 目标为 Debian 13 / PVE 9 / x86_64，SVM 可用。上游要求 **运行中的 Linux ≥ 7.2**。此前的 `udmabuf` 大页映射在 AMD 上可能破坏来宾内存，低于门槛时停止启动。此方案使用 [PVE 的 7.3 可选内核](https://forum.proxmox.com/threads/opt-in-linux-7-3-kernel-for-proxmox-ve-9-available.187665/)。若已有可用的 7.2 或更新内核，区分上游最低要求和项目选型。
2. 普通账号能打开 `/dev/kvm`、`/dev/udmabuf` 和目标 GPU 的 render 节点。`lspci` 中 `1002:15bf` 由 `amdgpu` 使用。`vulkaninfo` 能找到对应硬件及 RADV，`reims-ctl gpus` 能列出该设备。单看命令退出码或看见任意 Vulkan 设备都不够。
3. 存储已挂载，支持可执行文件、普通用户权限和虚拟磁盘。预留宿主、已有 VM、安装缓存与磁盘增长空间。若 VM 同名、登记目录丢失或磁盘归属不清，先核实 `reims-ctl show "$VM_NAME"` 及挂载状态，禁止重新创建覆盖。

## 部署

在有本仓库的环境先核读 [README](../../README.md)、`scripts/lib/common.sh` 和下面的脚本。核对版本、参数与权限后按阶段操作。只读诊断到上节为止。

| 阶段 | 动作 | 进入下一步前确认 |
| --- | --- | --- |
| 01 · 宿主 | 管理员运行 `scripts/01-setup-pve-host.sh`。先用 `apt-get -s install proxmox-kernel-7.3` 检查候选与冲突。脚本还会安装 Mesa、labwc、foot、PipeWire、运行库并配置账号。 | 若需要切换内核，安排维护窗口再重启。核实 `uname -r` 为目标 `7.3.x-pve`、存储和原有服务恢复。没有候选时先查官方仓库，不擅自改源或移除 PVE 包。 |
| 02 · Reims | `scripts/02-install-reims.sh` 安装配套发行包。记录 `REIMS_CHANNEL`（`stable` 或 `nightly`）和实际二进制版本。脚本固定安装器，通道内的版本仍会更新。 | 新登录后核对 `command -v reims-ctl`、`doctor`、`gpus` 和 `create --help`。保留成套 QEMU、固件及工具，勿替换 PVE 系统 QEMU。 |
| 03 · 显示 | 先验证本机可使用普通账号运行 labwc。仅在可信物理控制台且允许免密登录时，由管理员运行 `scripts/03-setup-local-display.sh`。首轮可用 `VM_AUTOSTART=0` 保留手动启动。 | 此选项仅关闭 VM 自启，tty1 仍会自动登录。若不允许自动登录则跳过 03，使用本机交互登录。不要重启正在使用的 getty。 |
| 04 · VM | 仅为新实例运行 `scripts/04-create-macos-vm.sh`。按可用资源设 `VM_MEM`、`VM_CPUS`、`VM_DISK_SIZE`、`VM_RES`，先用 1920×1080。仅在唯一匹配 780M 时自动选卡。 | 核对 `show` 中的镜像、显示后端和 GPU。创建脚本不启动窗口。从本机 labwc 会话的 foot 中执行 `reims-ctl start "$VM_NAME"`，已自动启动时不要重复执行。 |

若只复制了本技能，按[上游安装文档](https://github.com/steelbrain/reims-vgpu/blob/master/docs/install.md)准备相同环境。管理员按已确认的软件源安装 `proxmox-kernel-7.3`、`libfdt1`、`libslirp0`、`libspice-server1`、`mesa-vulkan-drivers`、`vulkan-tools`、`labwc`、`foot` 和 `wayland-utils` 及所需依赖。使用专用账号解压并核验[上游 Linux x86-64 发行包](https://github.com/steelbrain/reims-vgpu/releases)。在本机活动 VT 登录后用 `labwc -s foot` 打开终端。新实例示例中 `VM_GPU` 取自本次 `gpus` 的目标序号。创建成功后在该终端执行 `reims-ctl start "$VM_NAME"`。

```sh
reims-ctl create "${VM_NAME:?请先指定未占用的名称}" --macos tahoe \
  --graphics reims-vgpu --gpu "${VM_GPU:?请先核实 780M 的序号}" \
  --resolution 1920x1080
```

在线 Recovery 选择重新安装，只选虚拟系统盘。需要离线介质时改用[官方来源与离线步骤](../../docs/resources-and-tools.md)或[上游使用说明](https://github.com/steelbrain/reims-vgpu/blob/master/docs/using-reims-ctl.md)。`--offline` 仍需宿主事先下载。成功安装后 `reims-ctl eject "$VM_NAME"`，下一次启动验证已脱离安装介质。

## 按现象定位

- **没有 KVM 或 udmabuf**。检查 BIOS 的 SVM、`kvm_amd` 和当前内核配置 `CONFIG_UDMABUF`。核对 `grep '^CONFIG_UDMABUF=' "/boot/config-$(uname -r)"` 的结果，区分模块 `m`、内建 `y` 和未配置。若配置为模块且节点缺失，获准后由管理员加载 `modprobe udmabuf`。内建驱动不会出现在 `lsmod`。节点已存在则核对实际属组与 udev 规则。KVM 与 udmabuf 通常属于 `kvm`，渲染节点常属 `render`。更改组后重新登录。只授予所需设备权限，避免全局可写。再以运行账号复测 `doctor`。
- **只有 llvmpipe 或选错卡**。先查 `amdgpu`、固件、render 节点以及 Mesa 的 Radeon Vulkan ICD。检查 `VK_DRIVER_FILES`、`VK_ICD_FILENAMES`、`DRI_PRIME` 和 `MESA_VK_DEVICE_SELECT` 是否限制设备。`llvmpipe` 和 RADV 共存可以正常，关键是实际选中哪一个。根据 `gpus` 的 `[1002:15bf]`、PCI 位置与驱动确认从 1 起算的序号，停机后用 `reims-ctl set "$VM_NAME" --gpu "$VM_GPU"`，下次启动再核对 `show` 和日志。不要把 PCI ID 当作序号。
- **VM 在运行，本机没窗口**。先用 `reims-ctl view "$VM_NAME"` 确认来宾是否有画面。检查本机登录用户、`XDG_RUNTIME_DIR`、`WAYLAND_DISPLAY`、`wayland-info`、`~/.config/labwc/autostart` 与 `${XDG_STATE_HOME:-$HOME/.local/state}/um780-reims/autostart.log`。排除 `--headless`、`REIMS_VGPU_WINDOW=0` 或从错误会话启动。正常关机后在 foot 试一次 `reims-ctl start "$VM_NAME" --env SDL_VIDEO_DRIVER=wayland`，不要全局强制显示后端。
- **快捷键冲突**。先查窗口标题、安装版本和实际 `rc.xml`。支持的版本用 `Ctrl+Alt+Super` 释放捕获，切回窗口会再次申请。`Ctrl+Alt+Enter` 切换全屏。Super 在来宾对应 ⌘。本仓库 [labwc 配置](../../configs/labwc/rc.xml) 另用 `Ctrl+Alt+K` 切换宿主快捷键，`Ctrl+Alt+T` 打开 foot，`Ctrl+Alt+Tab` 切窗。先正常关机再用 `Ctrl+Alt+Shift+Q` 退出合成器。保留其他 VT 作为退路。
- **能进桌面但卡顿或无声**。来宾用 `system_profiler SPDisplaysDataType` 查 Metal，核对 `kmutil showloaded` 中匹配本版的 Reims 驱动。新版使用 `ReimsGraphics`，不要按旧教程补装 AppleParavirtGPU。宿主用 `wpctl status` 和 `reims-ctl audio-devices` 核实 PipeWire 默认输出，分别测试 HDMI/DP 与模拟音频。

## 维护与交付

- 调参前记录原值，先改一项，正常关机后冷启动复测。优先从 macOS 关机。需用 CLI 时核对 `stop --help`，支持时用 `reims-ctl stop "$VM_NAME" --timeout 0` 等待来宾退出。默认超时后可能断电。不要用关窗口、强停或丢弃挂起状态替代关机。
- 更新内核、Mesa 或 Reims 前先恢复挂起的 VM 并正常关机，冷备 VM 目录、外置磁盘、注册表、OpenCore 和 OVMF 变量。默认注册表为 `~/.config/reims-ctl/vms.toml`，实际目录以 `list --json` 中的 `dir` 为准。确认备份可恢复，再按原通道执行 `reims-ctl update`。重新打开 CLI，复核 `doctor`、`gpus` 和冷启动。镜像可能在下次启动时重建。黑屏先回到已验证的内核或配套发行包，若回退到低于 7.2 的内核，只恢复宿主服务。
- 撤销本仓库的自动登录与显示配置时，核对原账号、路径和手工修改，使用 `scripts/03-setup-local-display.sh --disable`。它不停止当前会话，也不删除 VM。不要覆盖用户后续修改。
- 最终分开报告宿主服务、普通账号设备权限、选中的 RADV、来宾 Metal、物理显示、键盘释放、声音和冷启动。每项写明已验证、失败或待验证及下一步。仅输出脱敏证据。保留本机私有备份，勿提交身份值、磁盘、日志包或登录信息。
