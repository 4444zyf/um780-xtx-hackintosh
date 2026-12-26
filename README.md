# Minisforum UM780 XTX 黑苹果方案 · Proxmox VE 9 + reims-vgpu

[![Platform](https://img.shields.io/badge/Host-Proxmox%20VE%209%20%2F%20Linux%207.3-E57000)](https://forum.proxmox.com/threads/opt-in-linux-7-3-kernel-for-proxmox-ve-9-available.187665/)
[![Guest](https://img.shields.io/badge/Guest-macOS%20Tahoe%2026.7.5-000000?logo=apple)](https://github.com/steelbrain/reims-vgpu)
[![GPU](https://img.shields.io/badge/iGPU-Radeon%20780M%20%2F%20RADV-ED1C24?logo=amd)](docs/hardware-profile-um780-xtx.md)
[![License](https://img.shields.io/badge/License-MIT%20%2F%20GPL--2.0%2B%20or%20LGPL--3.0%2B-blue)](LICENSE)

在 **Minisforum UM780 XTX（AMD Ryzen 7 7840HS / Radeon 780M / Intel AX210）** 上，借助 [steelbrain/reims-vgpu](https://github.com/steelbrain/reims-vgpu) 在 Proxmox VE 9（QEMU/KVM）中运行 **x86-64 macOS Tahoe `26.7.5`**。Linux `amdgpu` 继续管理核显与 DP/HDMI 物理输出，客户机 Metal 3 图形调用交由 Mesa RADV / Vulkan 加速，SDL3 窗口经轻量 Wayland 合成器 `labwc` 无边框全屏直出显示器——**开机即进桌面、拔网线自动切 Wi-Fi、避开传统 AMD 780M VFIO Reset Bug**。

> **合规提示**：[macOS Tahoe 软件许可第 2 节](https://www.apple.com/legal/sla/docs/macOSTahoe.pdf)将标准虚拟化许可限定于符合条件的 Apple 品牌电脑。本仓库**不分发** macOS 镜像、EFI、固件、内核扩展二进制（`.kext`）、序列号、私有网络信息或虚拟磁盘；仅提供部署脚本、脱敏配置模板、实测文档与上游开源补丁。

## 实测状态与能力边界

以下结果基于真实 Minisforum UM780 XTX（PVE 9.1.1 / `7.3.11-1-pve` / Mesa 25.0.7 RADV `1002:15bf` / `reims-vgpu 2026-12-25.481482c` / `labwc` 原生 Wayland / macOS `26.7.5 (25G450)`）：

| 模块 | 状态 | 说明与边界 |
| --- | --- | --- |
| Metal 3 图形加速 | 已验证 | Radeon 780M (`1002:15bf`) → Mesa RADV / Vulkan，原生 Wayland 无边框全屏 |
| 冷启、重启与直进桌面 | 已验证 | `12 vCPU / 10 GiB RAM / 320 GiB APFS` 单用途调优；2 次冷启 + 3 次连续重启（同 QEMU PID `0.0 ms` 复位）+ 整机冷重启无人值守直进 macOS + HDMI 热插拔 |
| 视频硬件解码 | 已验证 | H.264 1080p60（`4.7%` CPU）与 HEVC 10-bit 1080p60（`5.1%` CPU，零拷贝 `dma-buf`）VA-API 硬解流畅，零 `amdgpu`/VCN 超时；QuickTime 不直接播 `.mp4` 封装 AV1 |
| 功耗与屏幕休眠 | 已验证 | `EPP=balance_power` 后桌面空闲 `5.99 W → 3.57 W`（`-40.4%`），屏幕休眠期间 VNC/SSH 保持在线；客户机不做传统 S3 睡眠 |
| 双网卡静态 IP + 远程入口 | 已验证 | `vmbr0` + `NetworkManager` Wi-Fi 自动回落；`avahi` Bonjour + `Open Screen Sharing`（`5900`，含 TCC 坑位说明）+ SSH（`2222`） |
| SMBIOS 与基础「洗白」核查 | 已验证 | `iMac20,1`、`kern.hv_vmm_present=0`、`IOBuiltin=Yes`、`AppleSMC`、SIP `enabled`、NVRAM 持久读写（不含真实三码） |
| AX210 (`iwlmvm`) 共存压测 | 已验证（实验性） | 在宿主 5 GHz 信道 48 / 160 MHz、`power_scheme=2` 下完成 20 轮启停、`6↔149` 跳频、扫描与主动重连预拆及真实 NM `1.52.1` 冒烟，`devcoredump=0`、`dmesg` 固件报错 `0` |
| macOS 26.7.5 AWDL 驱动 | 已验证（驱动层） | `ReimsWlanAwdl.kext` 适配 `xnu-12377.161.15.702.20~3` 并成功加载，无 `UnknownKernel`，`awdl0` 已 `UP`（`fe80::`） |
| 双向 AirDrop 文件收发 | 待验收 | 验证结束时客户机停留在 `loginwindow`；需登录图形桌面启动 `sharingd` 后用真实设备实测收发 |
| 2.4 GHz 上行 / 漫游 / NM 重启 | 未实测 | 仅实测 5 GHz 信道 48 上行与主动 `nmcli con up` 重连序列 |
| `iwlmvm power_scheme=1` | 待生效 | 已写入 [iwlwifi-awdl.conf](configs/modprobe.d/iwlwifi-awdl.conf)，待下次 PVE 重启后生效并复测 |
| AirPlay 接收 / FairPlay DRM | 受限 | AirPlay 需宿主 Wi-Fi 连接信道 149；Apple TV+ / Netflix Safari 等硬 DRM 在虚拟 GPU 下受限 |
| 挂起与系统大版本升级 | 受限 | 开启 `--wireless` 时暂不支持 `reims-ctl suspend`；macOS 27 Wi-Fi 驱动尚未被上游支持，请关闭大版本自动更新 |

## 架构总览

```mermaid
flowchart LR
  subgraph Guest["macOS Tahoe 26.7.5 (x86-64)"]
    UI["桌面 / Metal 3 / QuickTime"]
    KEXT["ReimsGraphics · ReimsWlan · ReimsWlanAwdl"]
    UI --> KEXT
  end

  subgraph Host["Proxmox VE 9 · Linux 7.3.x-pve"]
    QEMU["QEMU/KVM + reims-vgpu"]
    RADV["Mesa RADV / Vulkan + VA-API"]
    LABWC["labwc 原生 Wayland (tty1)"]
    NM["NetworkManager + bt-arbiter + awdl-radio"]
    WD["um780-wifi-watchdog · power-tune · avahi"]
  end

  subgraph HW["UM780 XTX 硬件"]
    IGPU["Radeon 780M (1002:15bf) → DP / HDMI"]
    WIFI["Intel AX210 (8086:2725) + BT (8087:0032)"]
    LAN["双 Realtek 2.5GbE (vmbr0)"]
  end

  KEXT --> QEMU
  QEMU --> RADV --> LABWC --> IGPU
  QEMU --> NM --> WIFI
  NM -.-> WD
  QEMU --> LAN
```

## 路线对比

| 路线 | 显示输出 | 适合场景与代价 |
| --- | --- | --- |
| **本方案（PVE 9 + reims-vgpu）** | 主机 DP / HDMI，经 `labwc` 合成器直出 | 共享核显、避开 780M VFIO Reset Bug、可与 PVE 其余服务并存、无需扩展坞。依赖 Linux ≥ 7.2 与 Vulkan 栈。 |
| 裸机 [nullarc](https://github.com/luuumi-dev/nullarc) | 主机板载输出，由 macOS 直接接管 | 研究原生 780M 驱动。需核对外接显示兼容性，启动裸机 macOS 时同机 PVE 不可运行。 |
| OCuLink + RX 6600 直通 | 外接独显视频接口 | 需要客户机独占兼容独显时考虑。需另备供电、扩展坞与 M.2 槽，且须排查 IOMMU 与 BACO 复位。 |

> **管理边界**：这里的 macOS 由专用普通用户的 `reims-ctl` 与配套 QEMU 管理，**不注册**为 PVE 的 `qm` 虚拟机（WebUI 中不可见，PVE 的 VM 启停、备份与 HA 不自动覆盖它）。基础四步脚本不会改动网桥、`/etc/network/interfaces`、SSH、WebUI 或既有 VM。

## 仓库结构

~~~text
.
├── LICENSE                              # MIT（脚本与文档；patches/ 遵循上游双许可）
├── README.md                            # 本文件
├── configs/
│   ├── avahi/hackintosh-screen-sharing.service  # Bonjour (_rfb / _ssh / _device-info)
│   ├── labwc/{autostart,rc.xml}         # 原生 Wayland 全屏、HDMI 热插拔与宿主快捷键
│   ├── modprobe.d/iwlwifi-awdl.conf     # Intel AX210 iwlmvm / fw_restart / bt_coex 参数
│   ├── networkmanager/10-pve-unmanaged.conf     # 隔离 PVE 网桥接口，避免与 ifupdown2 冲突
│   ├── sysctl.d/99-pve-dual-net.conf    # 拔网线自动切换 Wi-Fi 路由与 ARP 参数
│   └── systemd/
│       ├── getty@tty1.service.d/autologin.conf  # tty1 免密自动登录模板
│       ├── mac-direct-net.service       # 可选网线直连助手服务
│       ├── um780-power-tune.service     # 安全功耗调优自启单元
│       └── um780-wifi-watchdog.{service,timer}  # Wi-Fi 失联自愈看门狗单元
├── docs/
│   ├── amd-gpu-reset-bug.md             # AMD GPU Reset Bug 对比与自检方案
│   ├── ax210-awdl-airdrop-coexistence.md        # 方案 C 设计、实测压测与回退说明
│   ├── hackintosh-post-install-and-tuning.md    # 休眠功耗、VA-API 硬解与洗白清单
│   ├── hardware-profile-um780-xtx.md    # 硬件档案、PCI/USB ID 与内存预算
│   ├── opencore-and-kexts-guide.md      # OpenCore 镜像安全修改、Kext 与 ACPI 指南
│   ├── resources-and-tools.md           # 2025–2026 教程、社区技能与官方介质渠道
│   └── troubleshooting.md               # 内核、显卡、键盘、音频及网线直连排障
├── patches/
│   ├── README.md                        # 补丁说明、构建、部署与回退（GPL-2.0+ OR LGPL-3.0+）
│   └── reims-vgpu-89d1df9-ax210-awdl-26.7.5.patch  # 15 个纯文本源文件干净补丁
├── scripts/
│   ├── 01-setup-pve-host.sh             # 安装 PVE 7.3 内核、依赖、Wayland 组件与专用账号
│   ├── 02-install-reims.sh              # 校验安装用户版 reims-ctl（支持 SOCKS5 转接）
│   ├── 03-setup-local-display.sh        # 配置 tty1 自动登录与 labwc 启动/回退
│   ├── 04-create-macos-vm.sh            # 按 780M 设备 ID 创建 macOS VM（默认不弹窗）
│   ├── helpers/
│   │   ├── connect-screen-sharing.sh    # 客户机连接助手（优先有线、回退 Wi-Fi）
│   │   ├── mac-direct-net.sh            # 可选 Mac 网线直连助手
│   │   ├── um780-power-tune.sh          # EPP=balance_power 等安全功耗调优脚本
│   │   └── um780-wifi-watchdog.sh       # 参数化 Wi-Fi 失联自愈看门狗脚本
│   └── lib/{common.sh,with-proxy.sh}    # 公共函数与回环地址临时 SOCKS5 转接
└── skills/um780-xtx-hackintosh/SKILL.md # 可复用的部署、诊断与排障 Agent Skill
~~~

`upstream/`、`downloads/`、`local/`、`screenshots/`、`*.qcow2*`、`*.kext`、`*.plist` 与私密凭据均已加入 [.gitignore](.gitignore)，不会进入版本控制。

## 快速部署（4 步）

在目标 **Proxmox VE 9 / Debian 13 amd64** 宿主上执行。操作前请先备份原有 VM 与网络配置，确认 BIOS 已开启 SVM 且核显未绑定至 VFIO。

### 01 · 准备宿主、内核与专用账号（root）

~~~bash
export REIMS_USER=reims
export REIMS_HOME=/mnt/pve/wd/reims
export REIMS_DIR="$REIMS_HOME/reims-ctl"
export REIMS_CHANNEL=nightly
export SOCKS5_PROXY=""
export VM_NAME=mac
export VM_AUTOSTART=1
./scripts/01-setup-pve-host.sh
~~~

- 请按实际本地存储调整 `REIMS_HOME`（父目录须存在且支持 Unix 权限、可执行文件与稀疏磁盘）。
- 脚本安装 [PVE 9 可选 7.3 内核](https://forum.proxmox.com/threads/opt-in-linux-7-3-kernel-for-proxmox-ve-9-available.187665/)、Mesa、`labwc`、`foot`、PipeWire 等组件，将专用账号加入 `kvm,render,video,input,audio` 组并启用 linger；**不会**自动修改软件源或自动重启。
- 在维护窗口重启后执行 `uname -r` 确认已切至 `7.3.x-pve`，且既有网络与存储正常。若步骤 01 自定义过 `REIMS_USER`、`REIMS_HOME`、`REIMS_DIR` 或 `VM_NAME`，请在新的管理 shell 中重新导出相同变量后再运行步骤 02–04。

### 02 · 安装用户版 `reims-ctl`

~~~bash
./scripts/02-install-reims.sh
~~~

- 固定审阅过的 [上游 `get.sh`](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/scripts/get.sh) 并校验 SHA-256。默认显式使用 `nightly` 通道（核查时的周版缺少截图与全屏热键，[nightly-2026-12-25.481482c](https://github.com/steelbrain/reims-vgpu/releases/tag/nightly-2026-12-25.481482c) 已具备）。
- 如需代理，给 02、04 传入无凭据的 `SOCKS5_PROXY=socks5h://<地址>:<端口>`（临时使用回环地址 `tinyproxy-bin` 转接，命令结束即清理，不写入登录配置）。
- 结束后核对 `reims-ctl doctor` 与 `reims-ctl gpus` 中出现 `[1002:15bf]`。

### 03 · 启用本机 Wayland 自动显示（root）

~~~bash
./scripts/03-setup-local-display.sh
~~~

- 仅配置 `getty@tty1.service` 免密自动登录与 `.bash_profile` 启动条件，tty2–tty6 与 SSH 不拉起 `labwc`。原文件自动备份至 `~/.config/um780-reims/display/`。
- 如需先在本机检查环境而不自动启动 VM，传入 `VM_AUTOSTART=0`。脚本不会中断当前 tty1。

### 04 · 创建 macOS VM 并进入本机桌面

~~~bash
MACOS_VERSION=tahoe VM_MEM=6G VM_CPUS=6 VM_RES=1920x1080 \
  ./scripts/04-create-macos-vm.sh
~~~

| 参数 | 默认值与说明 |
| --- | --- |
| `VM_NAME` | `mac`（须与 03 保持一致；同名已登记时脚本会中止保护） |
| `MACOS_VERSION` | `tahoe`（经 Apple 恢复镜像在线安装；也支持 `26` 或 `latest`） |
| `VM_MEM` / `VM_CPUS` | `6G` / `6`（留给宿主及其他 VM 的安全起点）。仅运行 macOS（16 GB 物理内存 / Linux 可见约 `13.4 GiB`）时实测可调至 `10G` / `12`（保守档 `8G` / `8`） |
| `VM_RES` / `VM_BORDERLESS` | `1920x1080` / `false`（设为 `true` 请求无边框全屏） |
| `VM_DISK_SIZE` | `128G`（虚拟稀疏容量，实测可设为 `320G`） |
| `VM_GPU` | 自动匹配唯一的 `[1002:15bf]` 序号，亦可显式指定序号、名称、ICD 路径或 `auto` |

确认 tty1 无未保存工作后，从另一管理终端执行 `systemctl restart getty@tty1.service`（或重启宿主）进入 macOS 恢复环境安装。安装完成并能从系统盘进桌面后执行 `reims-ctl eject mac` 卸载安装介质。

## 进阶配置亮点

- **家电化开机直进 + HDMI 热插拔**：固定原生 Wayland 避免冷启 XWayland 竞态：
  ~~~bash
  reims-ctl set mac --borderless true --env SDL_VIDEO_DRIVER=wayland
  ~~~
  配合 [rc.xml](configs/labwc/rc.xml)（`<autoEnableOutputs>yes</autoEnableOutputs>`）与 [autostart](configs/labwc/autostart)（`unset DISPLAY`、`SDL_VIDEO_DRIVER=wayland`、PipeWire 自动取消静音）。
- **宿主双网口 + Wi-Fi 自动回落**：部署 [10-pve-unmanaged.conf](configs/networkmanager/10-pve-unmanaged.conf) 与 [99-pve-dual-net.conf](configs/sysctl.d/99-pve-dual-net.conf)，将 `wlp4s0` 交由 `NetworkManager` 管理（示例 `route-metric=600`）并从 `/etc/network/interfaces` 移除，拔网线后默认路由自动切换至 Wi-Fi。
- **固定屏幕共享与 SSH 入口（含 TCC 提醒）**：
  ~~~bash
  reims-ctl set mac --forward tcp:0.0.0.0:5900-:5900 --forward tcp:0.0.0.0:2222-:22
  ~~~
  配合 [hackintosh-screen-sharing.service](configs/avahi/hackintosh-screen-sharing.service) 发布 Bonjour `_rfb._tcp` / `_ssh._tcp` / `_device-info._tcp`，支持 [Open Screen Sharing](https://github.com/nekohasekai/open-screen-sharing) 与 [connect-screen-sharing.sh](scripts/helpers/connect-screen-sharing.sh)。
  **重要（macOS Sequoia / Tahoe TCC）**：切勿仅通过 SSH `launchctl` 启用屏幕共享（会导致黑屏/卡住、`screenCapture flag 0`），必须在 macOS 桌面「系统设置 → 通用 → 共享」手动开启「屏幕共享」开关以授予屏幕录制与输入控制权限。
- **安全功耗调优**：部署 [um780-power-tune.sh](scripts/helpers/um780-power-tune.sh) 与 [um780-power-tune.service](configs/systemd/um780-power-tune.service)，将 EPP 设为 `balance_power`（桌面空闲降功耗 `40.4%`，不激进启用 USB autosuspend 或 `powersupersave`）。
- **Intel AX210 (`iwlmvm`) + macOS 26.7.5 AWDL 实验性共存**：详见 [patches/README.md](patches/README.md) 与 [ax210-awdl-airdrop-coexistence.md](docs/ax210-awdl-airdrop-coexistence.md)。安装或测试前请先部署参数化 Wi-Fi 自愈看门狗（尽力而为）[um780-wifi-watchdog.sh](scripts/helpers/um780-wifi-watchdog.sh)（支持在 `/etc/default/um780-wifi-watchdog` 中覆盖 `WATCHDOG_GATEWAY`、`WATCHDOG_WIFI_DEV`、`WATCHDOG_WIFI_CONNECTION` 与 `WATCHDOG_NMCLI_WAIT`；未配置时自动按无线接口发现并缓存当前网关、接口名与活动 Wi-Fi UUID，探测绑定至该无线接口）。
  在专用普通用户的桌面会话外调用 `reims-ctl command` / `bluetooth-sharing` 时，需先执行 `export XDG_RUNTIME_DIR="/run/user/$(id -u)"`。

## 快捷键、日常运维与回退

| 按键 | 处理方 | 作用 |
| --- | --- | --- |
| `Super` / `Win` | macOS | 对应 `⌘` |
| `Ctrl + Alt + Enter` | reims | 切换全屏 |
| `Ctrl + Alt + Super` | reims | 释放键盘与指针抓取 |
| `Ctrl + Alt + K` | labwc | 切换 `ToggleKeybinds`（解决快捷键冲突） |
| `Ctrl + Alt + T` / `Ctrl + Alt + Tab` | labwc | 打开 `foot` 终端 / 切换宿主窗口 |
| `Ctrl + Alt + Shift + Q` | labwc | 退出 `labwc` 回到 tty1（建议先正常关闭 macOS） |
| `Ctrl + Alt + F2–F6` | 宿主 VT | 切换字符终端，`F1` 返回 tty1 |

~~~bash
reims-ctl list                                        # 或 list --json
reims-ctl show mac                                    # 查看当前配置与 GPU
reims-ctl screenshot mac --display 0 -o "$HOME/a.png" # 截屏（覆盖已有文件）
reims-ctl stop mac --timeout 0                        # 优雅关机并等待
./scripts/03-setup-local-display.sh --disable         # 回退 tty1 自动登录并恢复备份
~~~

备份时先关闭 macOS，使用支持稀疏文件的工具备份专用用户的 `~/.config/reims-ctl/`、`~/.local/share/reims-ctl/` 及独立 VM 目录。若 `7.3` 内核出现回归，可在引导菜单切回先前正常的 PVE 内核。

## 文档与资源索引

| 类别 | 文件 |
| --- | --- |
| 硬件与选型 | [hardware-profile-um780-xtx.md](docs/hardware-profile-um780-xtx.md) · [amd-gpu-reset-bug.md](docs/amd-gpu-reset-bug.md) |
| 安装与资源 | [resources-and-tools.md](docs/resources-and-tools.md) · [opencore-and-kexts-guide.md](docs/opencore-and-kexts-guide.md) |
| 调优与排障 | [hackintosh-post-install-and-tuning.md](docs/hackintosh-post-install-and-tuning.md) · [troubleshooting.md](docs/troubleshooting.md) |
| 无线共存与补丁 | [ax210-awdl-airdrop-coexistence.md](docs/ax210-awdl-airdrop-coexistence.md) · [patches/README.md](patches/README.md) · [reims-vgpu-89d1df9-ax210-awdl-26.7.5.patch](patches/reims-vgpu-89d1df9-ax210-awdl-26.7.5.patch) |
| 代理技能 | [skills/um780-xtx-hackintosh/SKILL.md](skills/um780-xtx-hackintosh/SKILL.md) |

## 许可证与致谢

- 本仓库的部署脚本、配置模板与文档采用 **[MIT License](LICENSE)**（`Copyright (c) 2026 4444zyf`）。
- [`patches/`](patches/README.md) 目录下的 `reims-vgpu` 源码补丁遵循上游许可证：**`GPL-2.0-or-later OR LGPL-3.0-or-later`**。
- 致谢 [steelbrain/reims-vgpu](https://github.com/steelbrain/reims-vgpu)、[Dortania](https://dortania.github.io/OpenCore-Install-Guide/)、[AMD-OSX](https://github.com/AMD-OSX/AMD_Vanilla)、[acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg)、[luuumi-dev/nullarc](https://github.com/luuumi-dev/nullarc) 与 [nekohasekai/open-screen-sharing](https://github.com/nekohasekai/open-screen-sharing)。
