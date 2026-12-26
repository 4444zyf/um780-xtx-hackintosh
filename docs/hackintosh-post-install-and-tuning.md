# UM780 XTX 黑苹果后期调优：休眠功耗、视频硬解与洗白清单

本文汇总在 Minisforum UM780 XTX（Ryzen 7 7840HS / Radeon 780M `1002:15bf` / PVE 9.1.1 + `7.3.11-1-pve` + `reims-vgpu 2026-12-25.481482c` + macOS Tahoe `26.7.5`）上实测的功耗优化、硬件视频解码与 SMBIOS「洗白」核查记录。全部数据已脱敏，不含序列号、MLB、UUID、ROM、MAC 地址或私有网络凭据。

## 1. 休眠与功耗实测及优化

### 实测环境
- 配置：`12 vCPU / 10 GiB RAM / 320 GiB APFS`，`--borderless true --wireless true`，`labwc` 原生 Wayland 输出。
- 采样方式：PVE 宿主连续 10 秒读取 RAPL `package-0`、`core` 能量增量，以及 `amdgpu` `power1_average` 与 `k10temp` 平均值。

### 实测对比

| 场景 | CPU 调频策略 | `package-0` | `core` | `amdgpu avg` | 温度 |
| --- | --- | ---: | ---: | ---: | ---: |
| 桌面空闲（基线） | `powersave` / `performance` | `5.99 W` | `0.16 W` | `6.24 W` | `37.1 °C` |
| 屏幕休眠（基线） | `powersave` / `performance` | `5.72 W` | `0.17 W` | `5.76 W` | `34.8 °C` |
| **桌面空闲（优化后）** | `powersave` / **`balance_power`** | **`3.57 W`**（**-40.4%**） | `0.03 W` | **`3.57 W`**（**-42.8%**） | **`32.7 °C`** |
| **屏幕休眠（优化后）** | `powersave` / **`balance_power`** | `5.02 W` | `0.17 W` | `5.01 W` | `34.6 °C` |

- 屏幕休眠期间（macOS `pmset displaysleepnow`）局域网屏幕共享（`5900`）与 SSH（`2222`）均保持在线，按任意键即可唤醒且画面正常。
- 优化后「屏幕休眠」功耗略高于「桌面空闲」来自 macOS 息屏过渡期的后台 `powerd` 活动，整体仍低于基线。

### 已落地的安全持久化优化

- 宿主机 `/usr/local/sbin/um780-power-tune.sh`（模板见 [um780-power-tune.sh](../scripts/helpers/um780-power-tune.sh)）+ `um780-power-tune.service`（模板见 [um780-power-tune.service](../configs/systemd/um780-power-tune.service)，开机自启）：
  - `energy_performance_preference` 设为 `balance_power`（负载瞬时升频，空闲功耗显著下降）
  - `amdgpu` `power_dpm_force_performance_level` 保持 `auto`
  - `snd_hda_intel` `power_save=1`
  - `vm.dirty_writeback_centisecs=1500`
  - 不强行启用激进 USB autosuspend 或 `pcie_aspm=powersupersave`，避免蓝牙/Wi-Fi/2.5GbE 断连或唤醒异常。
- macOS 客户机：
  ~~~bash
  sudo pmset -a displaysleep 10 sleep 0 disksleep 0 womp 1
  ~~~

### 休眠与挂起边界说明

- **宿主机**：支持 `freeze` / `mem` / `disk`，当前 `mem_sleep` 为 `[s2idle]`。若将 UM780 当作随时可被 `vnc://` / `ssh` 唤醒的桌面主机，建议保持宿主机不进入 `s2idle`，仅启用 macOS 屏幕休眠。
- **客户机 S3**：QEMU 默认参数含 `ICH9-LPC.disable_s3=1`，因此客户机不做传统 S3 整机睡眠，保持 `sleep 0` 可防止远程访问中断。
- **`reims-ctl suspend`**：上游当前不支持在开启 `--wireless`（共享宿主机 Wi-Fi/蓝牙）时挂起 VM。如需使用磁盘挂起，请先 `reims-ctl set mac --wireless false` 并重启 VM。

## 2. 硬件视频解码播放实测

使用宿主 `ffmpeg 7.1.6` 生成 1080p 测试片源，拷贝至 macOS 后通过 QuickTime Player 播放，同时核查 `reims-vgpu` 的 `VA-API` / `dma-buf` 零拷贝日志与内核 `amdgpu` 状态。

| 编码与规格 | 播放结果 | `reims-vgpu` VA-API 日志证据 | 功耗（APU `pkg` / `gpu_avg`） | `VTDecoderXPCService` |
| --- | --- | --- | --- | ---: |
| H.264 1080p60 (`yuv420p`) | 流畅硬解 | 两段会话共 `600 + 250` 帧全部硬解落地设备缓存，`0` 跳过、`0` 失败；单帧耗时 `2.907 ms` / `3.815 ms` | `15.57 W` / `16.90 W` | `4.7%` CPU |
| HEVC 10-bit 1080p60 (`yuv420p10le`, `hvc1`) | 流畅硬解（实截第 `318` 帧清晰） | `VA-API` HEVC 会话启用，`688` 个 `dma-buf` 供宿主视频解码写入（`0` 失败），`683` 个满足 256 字节对齐零拷贝；累计落地 `1267` 帧 | `8.96 W` / `10.12 W` | `5.1%` CPU |
| AV1 1080p30 (`yuv420p`) | QuickTime 未直接播放 | 宿主 VA-API 已向 VideoToolbox 宣告支持 `AV1 Main 8/10-bit`（最高 `8192x4352`） | `4.66 W`（空闲） | — |

- 整个播放过程 `journalctl -k -b` 中 **零 `amdgpu` / `VCN` / `U27` 超时或复位错误**。
- 说明：在 `iMac20,1` SMBIOS 下，macOS 自带 QuickTime Player 默认不直接打开 `.mp4` 封装的 AV1；日常播放 AV1 建议使用 Safari、Chrome、IINA 或 VLC。

## 3. 黑苹果「洗白」与后置检查清单

### 本机实测核查结果（均已脱敏）

| 检查项 | 实测结果 | 作用 |
| --- | --- | --- |
| `sysctl -n kern.hv_vmm_present` | `0` | 隐藏虚拟化标志，避免 Apple Account / App Store 拒绝登录 |
| 机型 / `board-id` | `iMac20,1` / `Mac-CFF7D910A743CAAF` | 兼容 macOS 10.15.6 至 26 的标准桌面 SMBIOS |
| 网卡内建属性（`en0` / `en1`） | 均为 `IOBuiltin = Yes` | iServices（iCloud / App Store / iMessage）前置条件 |
| `AppleSMC` | 已加载（`3.1.9`） | 电源与传感器管理正常 |
| Reims 核心 kext | `ReimsGraphics`、`ReimsWlan`、`ReimsWlanAwdl` 均已加载 | Metal 3 加速与原生 Wi-Fi / 蓝牙 / AirDrop 共享 |
| NVRAM 持久读写 | 测试变量写入/读回/删除通过，`MLB`（17 位）与 `ROM`（6 字节非占位）均存在 | 确保启动项与 iServices 状态可持久化 |
| 系统完整性保护（SIP） | `enabled` | 默认安全状态 |
| 序列号 / UUID | 12 位合规前缀（非空、非占位）、36 位标准 UUID | 每个 OpenCore 镜像独立生成 |

> **切勿公开自己的真实三码**：`SystemSerialNumber`、`MLB`、`SystemUUID` 与 `ROM` 仅应保存在私有环境；`reims-ctl` 在重建 `opencore.qcow2` 时会自动保留当前身份并把旧镜像备份为 `opencore.old.qcow2`。

### 如需重新生成独立三码

在停止 VM 后，可用配套 `reims-util` 生成新身份（务必同步备份旧的 `opencore.qcow2` 与 `OVMF_VARS.fd`）：

~~~bash
reims-util opencore --model iMac20,1 -o /path/to/new-opencore.qcow2
# 若要指定已校验未注册的自定义三码，可传入：
# --serial <SERIAL> --mlb <MLB> --uuid <UUID> --rom <12位十六进制或MAC>
~~~

### 常见能力边界

- **Apple Coverage 校验**：登录 Apple Account 前，可在 Apple 官网保修查询页确认随机序列号显示「无法验证购买日期 / 未被占用」，切勿使用真实在保 Mac 的序列号。
- **FairPlay DRM**：本方案走虚拟 GPU（`reims-vgpu`），Apple TV+、Netflix Safari 等硬 DRM 流媒体受限属正常预期。
- **防自动升级破坏 Wi-Fi**：建议在「系统设置 → 通用 → 软件更新」关闭自动安装大版本更新（`reims-vgpu` 当前尚未支持 macOS 27 Wi-Fi 驱动）。
