# AMD GPU Reset Bug 会影响 UM780 XTX 上的 macOS 重启吗？

**当前 Reims 架构避开了经典的 VFIO 整卡复位问题。macOS 可以按正常流程重启，包括安装器的多次自动重启。** 保持物理 Radeon 780M 绑定 `amdgpu`，让 QEMU 通过 Mesa RADV 使用它。无需给核显绑定 `vfio-pci`、安装 `vendor-reset`、向 OpenCore 添加复位扩展，或为此重编 Reims。若画面冻结，先看失败发生在哪一层。

| 场景 | 需要重新初始化什么 | 对宿主的影响 |
|---|---|---|
| `mac` 内点“重新启动”或安装器重启 | 通常保留同一个 QEMU，清理虚拟显卡状态 | 不要求 780M 执行 PCIe 功能级复位（FLR） |
| macOS 正常关机后再 `start` | 新 QEMU 建立新的 Vulkan 逻辑设备 | 宿主驱动正常时无需重启 PVE |
| 780M 通过 VFIO 整卡直通 | 客户机直接驱动物理 GPU，复用时需让硬件可再次初始化 | 有二次启动失败、严重时须重启宿主的报告 |
| OCuLink RX 6600 通过 VFIO 直通 | 复用外接显卡和同卡音频功能 | 有成功案例，也有复位或电源状态故障。须验收具体板卡与外接链路 |

初版源码与公开资料核查于 2026-12-26。目标为 Ryzen 7 7840HS、Phoenix 780M `1002:15bf`、PVE 9 / Linux 7.3、x86-64 macOS。依据本地 [Reims 快照 `89d1df9f`](https://github.com/steelbrain/reims-vgpu/tree/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c) 和公开资料。本地 QEMU 子模块未展开，按仓库锁定的 [`b1e87429`](https://github.com/steelbrain/qemu-reims-vgpu/tree/b1e874296b2ddd4b1b30be4b43e4d8158b1fc332) 在线核读。该初版调研阶段未连接 PVE，未核实在用二进制或执行重启测试；后续已完成的实机重启与整机冷重启验收记录见[第 6 节](#6-实机验收记录um780-xtx)。

## 1. 为什么整卡直通会出现“第一次能开，第二次黑屏”

[整卡直通](https://docs.kernel.org/driver-api/vfio.html)时，宿主把要直通的 PCI 功能绑定给 `vfio-pci`，客户机驱动直接配置硬件。客户机复位、QEMU 退出及下次打开设备，都可能需要把它恢复到可初始化状态。若图形引擎、固件或电源状态未恢复，第二次驱动初始化可能黑屏、超时或卡在 D3 → D0。严重时重开 QEMU 无效，需先有序重启宿主，仍无效才考虑整机断电冷启动。

- [QEMU 的 VFIO 复位代码](https://github.com/steelbrain/qemu-reims-vgpu/blob/b1e874296b2ddd4b1b30be4b43e4d8158b1fc332/hw/vfio/pci.c#L3772-L3814)按能力调用专用处理、`VFIO_DEVICE_RESET` 或 PCI 热复位。[Linux 7.3](https://github.com/torvalds/linux/blob/v7.3/drivers/pci/pci.c#L5164-L5224)有设备专用、ACPI、FLR、PM、总线等方法。内核在 [VFIO 打开](https://github.com/torvalds/linux/blob/v7.3/drivers/vfio/pci/vfio_pci_core.c#L604-L619)及[关闭](https://github.com/torvalds/linux/blob/v7.3/drivers/vfio/pci/vfio_pci_core.c#L785-L810)时也会尝试复位。
- FLR 针对单个功能。公开的 [Phoenix `15bf` 配置空间样本](https://gist.github.com/MrWalshy/96eb461c07662f0c1b7bf9d612101200)显示 `FLReset-`，另一台机器的样本不能代替本机读数。APU 常与音频、USB 等功能共用上游桥，整条总线复位可能牵连宿主设备。[VFIO 的总线复位条件](https://github.com/torvalds/linux/blob/v7.3/drivers/vfio/pci/vfio_pci_core.c#L2454-L2483)与 IOMMU 隔离组是两件事。缺少 FLR 时仍有其他复位方式，有 FLR 或 `reset` 文件也不保证驱动能再次初始化。
- [7840HS / 780M 的实际报告](https://github.com/gnif/vendor-reset/issues/82#issuecomment-2800099578)在 PVE 关机再开 VM 时重现过故障。[同系列 780M 案例](https://github.com/gnif/vendor-reset/issues/82#issuecomment-3148672161)中，Ubuntu 正常停开可重复成功，强停后画面卡在最后一帧，Windows 11 装驱动后仅首次有输出，报告者曾需硬重启宿主。单条 `Inappropriate ioctl for device` 只说明该次复位调用失败，[PVE 仍可能继续启动](https://lists.proxmox.com/pipermail/pve-devel/2024-November/066059.html)。需要结合第二次启动、硬件功能和内核错误判断。

即使解决物理复位，也要单独解决客户机显卡驱动。[NootedRed 的适配资料](https://github.com/dortania/GPU-Buyers-Guide/blob/master/modern-gpus/amd-gpu.md#L388-L408)面向 Vega APU，[780M 的 RDNA 3 支持请求](https://github.com/ChefKissInc/NootedRed/issues/362)不能当作可用驱动的证据。不要据 Windows 或 Linux 直通成功推断 macOS 可直接驱动 Phoenix。

### 常见修复的适用范围

[`gnif/vendor-reset`](https://github.com/gnif/vendor-reset#supported-devices) 是需早期加载的 Linux 树外模块，为特定设备提供专用复位序列。[设备表](https://github.com/gnif/vendor-reset/blob/master/src/device-db.h)覆盖部分 Polaris、Vega、Navi 10/12/14 及 Rembrandt 680M，未列出 `15bf` 或 `73ff`。有[社区分支](https://github.com/lowell80/vendor-reset/commit/9ffeb25f075ef86229444cebbaa83766794b602e)将 `15bf` 按 `AMD_NAVI10` 处理，有人成功，也有[相同 CPU 找不到 BIOS ROM、复位失败](https://github.com/gnif/vendor-reset/issues/82#issuecomment-2848714896)的记录。仅添加设备 ID、提供 vBIOS、指定 `device_specific` 均不能保证复位。第三方模块还要适配实际 PVE 内核。

能核实的 [RadeonResetBugFix](https://github.com/inga-lovinde/RadeonResetBugFix) 是 Windows 客户机服务 `RadeonResetBugFixService.exe`，在正常关机前禁用 Radeon，启动后重新启用。强制停机和崩溃可能绕开它。本次未找到可核验的同名 `RadeonResetBugFix.kext` 项目或适用于这两张卡的 macOS 实测，勿将 Windows 教程照搬进 EFI。

## 2. Reims 在一次重启中做了什么

macOS 看到[虚拟显卡 `1234:5247`](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/architecture.md#L7-L12)，QEMU 将它注册为 [`reims-graphics-pci`](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/src/qemu.rs#L764-L780)，由 Reims 客户机驱动把 Metal 请求送入虚拟设备队列。宿主通过 metal2vulkan、[Mesa RADV 和 `amdgpu`](https://docs.mesa3d.org/drivers/radv.html)执行。即便“关于本机”显示了 Radeon 名称，物理 `15bf` 的 PCI 功能仍由 Linux 管理。`--gpu` 选择宿主渲染设备，不会转移 PCI 设备所有权。

1. **发起复位。** 默认 x86-64 [客户机重启时保留 QEMU](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/qemu.md#L1009-L1016)。[QEMU 注册的复位回调](https://github.com/steelbrain/qemu-reims-vgpu/blob/b1e874296b2ddd4b1b30be4b43e4d8158b1fc332/hw/display/reims-graphics-pci.c#L3894-L3911)停用中断投递，调用 [`rvg_graphics_device_reset`](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-c/src/graphics.rs#L1195-L1228)。客户机帧缓冲驱动启动时写 `STATUS=0`，也会触发虚拟设备清理。安装器如只重启用户空间，则不一定发生整机复位。
2. **隔开重启前后的请求。** [传输层](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-graphics/src/device.rs#L4292-L4384)递增代次 `epoch`，使旧任务失效，重置提交、完成及视频环形队列，结束各命令队列并撤销内存块授权。保留当前扫描输出（scanout），所以短时间停在上一帧不代表卡死。
3. **清理对象并等待旧任务完成。** [控制线程](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-graphics/src/device.rs#L5301-L5327)在接收新命令前执行 [`GraphicsControl::reset`](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu/src/graphics.rs#L4435-L4496)。[解码器](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu/src/graphics/decode/mod.rs#L5042-L5099)逐个释放上下文对象、纹理、映射和缓存，归还共享与私有内存块，丢弃待呈现帧。复位调用线程另做 [`settle_for_reset`](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu/src/graphics.rs#L4250-L4378)，等待旧队列、已提交 GPU 工作、完成回调和[视频会话](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu/src/graphics.rs#L7336-L7349)结束，防止旧写入落到新系统的页面。两条路径可并行，日志顺序不固定。
4. **关机再开机。** 正常关机退出 QEMU 时走[虚拟设备拆除流程](https://github.com/steelbrain/qemu-reims-vgpu/blob/b1e874296b2ddd4b1b30be4b43e4d8158b1fc332/hw/display/reims-graphics-pci.c#L2958-L2979) 和 [`rvg_graphics_device_release`](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-c/src/graphics.rs#L848-L877)。释放进程最后一个图形设备时，库最多等待 5 秒让相关引用释放，超时会[告警](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu/src/graphics.rs#L2858-L2876) `the GPU device stays for the process`，引用可能保留到退出。[退出前的最后清理](https://github.com/steelbrain/qemu-reims-vgpu/blob/b1e874296b2ddd4b1b30be4b43e4d8158b1fc332/hw/display/reims-graphics-pci.c#L3055-L3094)还会等待库停止使用 GPU。新进程重新建立 Vulkan 设备。5 秒并非整个关机过程的时限。

**怎样读 `the device was reset: 0 objects of 0 contexts dropped`？** 两个 0 表示此次清理时，解码器内已没有待丢弃的客户机对象和上下文。正常启动、驱动交接或客户机已自行清理都可能出现。对象数非零表示本次替客户机回收了残留对象，可回查此前是否有 panic 或强制复位。计数既非泄漏量，也不能证明全部显存已经归还。一次重启可打印多行，不能按行数统计重启轮次。[协议与显示保留规则](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/graphics-kext/design.md#L2736-L2761)及[对象清理测试](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu/src/graphics/tests.rs#L13176-L13287)与此一致。

### 如果重启时仍然停住

| 最先看到的证据 | 含义与处置 |
|---|---|
| `reset waiting:`，随后 `reset waited:` | 复位等 GPU 超过 2 秒就会提示，期间 QEMU 持有全局锁，窗口和客户机会暂停响应。随后完成可继续观察。这个 2 秒是 Reims 的提示阈值。 |
| `fatal: platform call the device's reset`，后接 `the GPU had not run the work`、队列或会话超时 | GPU 工作连续 30 秒无完成，或持续有进展但总等待超过 10 分钟，进程会结束。部分锁、队列处理和视频会话另有 30 秒限制。若是 CPU 回写等待出现 `went on without them`，该分支只警告并继续，应留存日志。 |
| `ERROR_DEVICE_LOST`、`rt-device-lost`，画面停住但声音或网络还在 | 该 Vulkan 逻辑设备已丢失。驱动超时、故障或其他宿主 GPU 负载都可能触发。[当前运行时不原地重建设备](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-vulkan/src/rt_platform/swapchain.rs#L115-L129)。先保存工作并正常关机，再启动 VM。若这时直接重启客户机，[整机复位入口](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu/src/graphics.rs#L2018-L2036)会因设备已丢失终止 QEMU，提示 `the host's GPU stopped before macOS restarted`。单纯 `STATUS=0` 不做这项致命检查。 |
| 内核有 `ring … timeout`、`GPU reset begin!`、页故障，或宿主桌面也黑屏 | 已涉及宿主 GPU 或驱动。核对同一时间、同一 PCI 地址及恢复结果。即使内核恢复成功，旧 Vulkan 设备仍可能不可用。若新进程也无法使用 GPU，停止重试，保护其他 VM 后安排宿主维护。硬断电只作最后手段。 |

详见[上游故障说明](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/known-issues.md#L1046-L1096)、[实际等待阈值](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu/src/graphics.rs#L763-L810)、[设备丢失日志](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-vulkan/src/rt_platform/command.rs#L55-L105)和 [Vulkan 规范](https://docs.vulkan.org/spec/latest/chapters/devsandqueues.html#devsandqueues-lost-device)。

## 3. 查到的真实缺陷与证据边界

截至核查日，在上游 [780M](https://github.com/steelbrain/reims-vgpu/issues?q=is%3Aissue+780M)、[RADV](https://github.com/steelbrain/reims-vgpu/issues?q=is%3Aissue+RADV)、[设备丢失](https://github.com/steelbrain/reims-vgpu/issues?q=is%3Aissue+ERROR_DEVICE_LOST)、重启、泄漏和挂起相关的公开 Issues、提交与本地源码中，**未找到当前快照在 `15bf` + Linux RADV 上因普通重启或重新启动 QEMU 而稳定复现、必须给宿主断电的报告**。这不排除驱动挂死或回归。下列证据的触发条件不同。

### 确有过与重启直接相关的软件错误

| 旧版现象或风险 | 上游处理与本机意义 |
|---|---|
| 同一 QEMU 内重启后，旧纹理、缓冲区、上下文和地址授权残留。下次 WindowServer 报 `refused the pin: Held`，随后大量命令失败 | [`da9c930a`](https://github.com/steelbrain/reims-vgpu/commit/da9c930aafbf69f10ba984a602bba9c0e4d152e4)补齐按上下文释放和代次隔离。这是已确认的虚拟设备状态泄漏，未限定 780M。当前源码已有此逻辑。 |
| 在队列已应答但尚未取走命令的瞬间重启，另一队列等待已取消的任务，复位可能死锁或 30 秒后退出 | [`29de5f36`](https://github.com/steelbrain/reims-vgpu/commit/29de5f36e0b989f2b7fdfae853506c824131195d)在复位时取消等待，[`68701c61`](https://github.com/steelbrain/reims-vgpu/commit/68701c61bfce5eec063a275f6c2debb8837eb19e)等待已开始的队列处理。死锁由模拟平台的回归测试验证，不应算作 780M 硬件故障。 |
| 复位后的迟到写回可能覆盖新客户机页面，或视频会话在复位后仍占用解码器与借用页面 | [`537a9b1f`](https://github.com/steelbrain/reims-vgpu/commit/537a9b1f141a3661ad624d08dea6f23299fa95c4)在 780M 的 Vulkan 单测中验证了跳过旧写回。[视频会话收尾](https://github.com/steelbrain/reims-vgpu/commit/3d4169adbbaf23f6064afbf3a870fc6bb136b296)、[已关闭但未结束的会话](https://github.com/steelbrain/reims-vgpu/commit/e69efb7c0de14b9d1c13c5992b771f50e8d40824)和 [CPU 暂存复制](https://github.com/steelbrain/reims-vgpu/commit/42c4aa929d31cd0cd66ce7be84073daa4adec5db)也已修正。后两项来自代码审查或测试，没有报告实际来宾损坏。 |

### 780M / Linux 上确实测到过什么

- **设备丢失可能迟报。** [本仓库锁定的运行时](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/Cargo.toml#L45-L49)在 [780M 的 RADV 测试](https://github.com/steelbrain/metal2vulkan/blob/4051e4eefe5938eb3917fcd71290e0cf04f1c92c/crates/metal2vulkan-runtime/README.md#L5737-L5748)中发现，内核复位打断提交后，信号量仍可能先到达目标值，命令一度显示完成，下一次提交才报设备丢失。[旧版还可能阻塞约 120 秒](https://github.com/steelbrain/metal2vulkan/commit/3f59e7b0f99d1cb83e048a21824d71e7ac8976d8)，已改为读取时间戳时不等待。定位时要向前对齐内核日志。
- **旧版队列互等。** [历史验证](https://github.com/steelbrain/reims-vgpu/commit/9da34985c2a0487997769c12375453a893612c86)在 780M 和 RX 7900 XTX 均复现过多条 Metal 队列共用 Vulkan 队列时的事件等待，约 20 秒后触发看门狗。当时上游改用提交顺序调度。该测试不涉及 PCI 设备重新分配。
- **内存映射生命周期错误，严重时宿主 GPU 挂死。** [VA 测试](https://github.com/steelbrain/reims-vgpu/commit/3df72a5c8733389a7ff1f3fcd0c16fb8e32e3852)在 Vulkan 仍引用页面时提前解除映射，780M 的 RADV 提交报 `-14/EFAULT` 并丢失设备。[另一项解码测试](https://github.com/steelbrain/reims-vgpu/commit/b31748b63707920149fb3de6a2b0e14551369677)在 780M、RADV、Linux 7.3.3 上触发 `amdgpu_hmm_invalidate_gfx` 内核故障，GPU 直到重启宿主才恢复。上游调整了这些测试，等导入的内存释放后再解除映射。两例都来自专门测试，未证明安装器重启会触发。
- **视频编码可能触发真实 GPU 复位。** [U27](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/video/bugs.md#L226)和[编码器源码](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-video/src/vaapi/va/encoder.rs#L6-L19)记录 Phoenix 与 Hawk Point 780M、Linux 7.3.1、Mesa 26.2.6 的复现。同进程关闭最后一个 H.264/HEVC 编码会话，再开新会话，2 至 4 轮内首帧可能写入未映射地址，VCN 视频引擎超时，内核尝试复位该队列，失败时可能复位整颗 GPU。触发点在 VA-API / radeonsi 编码路径。当前代码延迟销毁旧会话，通常等新会话的第二帧编码前再释放。上游在 Phoenix 上用保留会话的两种策略各跑过 40 轮，未复现卡死。[单帧会话另设 8 个或 64 MiB 的回收触发线](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-video/src/vaapi/va/encoder/kept.rs#L1-L30)，该规则只做过模型测试。若复现，先退出录屏、视频导出程序，改用软件编码做对照。
- **负载停顿与内存压力。** [B92](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/video/bugs.md#L60-L73)记录解除映射后，VA-API 解码可能等同一进程的 RADV 工作完成。[B107](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/video/bugs.md#L144-L160)在 780M 上用约 700 ms 的长计算任务使缺少后续关键帧的直播停住。只有视频停顿时，先减轻并行负载、重开播放或改软件解码。[B14](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/video/bugs.md#L18-L23)还指出多路解码会话缺少总显存预算，需限制并发。上述现象都不足以单独证明跨重启泄漏。
- **版本相关的旁证。** [#185](https://github.com/steelbrain/reims-vgpu/issues/185) 是 890M + Linux 6.18 上大页经 `udmabuf` 错映射导致客户机 panic。[当前 Reims 要求 Linux ≥ 7.2](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/qemu.md#L600-L615)，若宿主实际运行 7.3，已满足这项要求。[#291](https://github.com/steelbrain/reims-vgpu/issues/291) 是 Windows 专有驱动上的 780M `1002:1900` 在 `vkQueueSubmit2` 报错，维护者指向[专有驱动的流水线修复](https://github.com/steelbrain/metal2vulkan/pull/65)，不能外推至 Linux RADV。[#111](https://github.com/steelbrain/reims-vgpu/issues/111) 记录旧版在 NVIDIA V100 上空闲时常驻资源持续增长，维护者[确认已修复](https://github.com/steelbrain/reims-vgpu/issues/111#issuecomment-6910066736)。

### 挂起与恢复要单独判断

- [`reims-ctl suspend mac`](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/architecture.md#L1101-L1122) 将 VM 及图形状态保存到磁盘，成功后结束 QEMU。用 **`reims-ctl start mac`** 恢复，由新进程重建相同对象、地址和内容。[`resume mac`](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/src/cli.rs#L142-L163) 用于 QEMU 仍在的暂停状态，例如磁盘写满后腾出空间、保存或恢复中断。macOS 显示器休眠又是另一件事，默认 x86 配置[禁用 S3](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/qemu.md#L2223-L2248)。
- [#230 的维护者实测](https://github.com/steelbrain/reims-vgpu/issues/230#issuecomment-7962058832)记录 Linux 780M 上 macOS 11.7.11、26.7.2 各连续两轮挂起恢复，有 3D 或 WebGL 负载。该记录不等于在 UM780 XTX 上做过耐久测试。当前[已知限制](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/known-issues.md#L1148-L1186)比该早期评论更新。要求 Linux/KVM、支持的显卡、同一 GPU 和驱动。一般播放和暂停的视频已可保存。硬件编码、连续超过 64 MiB 没有可重新起播图像的视频流、间接命令缓冲、安装介质、整盘或 USB 磁盘、无线设备等仍可能阻止挂起。按提示解除条件，拒绝时通常原 VM 继续运行。
- 旧版 `--disk-controller virtio` 曾能保存但每次恢复都退出，原因是加载图形内存时触发 virtio-blk 的缓冲注册，见 [QEMU 修复 `84f49acb` 与回归记录](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/qemu.md#L3115-L3120)。默认 NVMe 不受这项影响。另有[恢复时虚拟 CPU 时钟不一致](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/lessons.md#L243)导致 `Non-monotonic time` panic 的历史修复。挂起状态绑定原 QEMU 版本，先恢复、正常关机再升级驱动。若已换驱动，优先恢复原环境。`start mac --discard-suspended` 会丢失未保存工作，仅在接受损失时使用。

**是否需要改源码？** 对本快照，无证据支持为普通重启另加补丁。旧版命中上述特征时，优先换到已含对应修复的配套构建，正常关机再开一次，使新 QEMU 生效。只有所用发行包尚缺经确认的修复且必须提前使用，才考虑按上游流程构建对应版本。不要单独替换不匹配的 QEMU、库和客户机驱动。

## 4. OCuLink 接 RX 6600 做 VFIO 直通

**如果目的只是让 `mac` 能反复重启，保留现有 Reims 即可。** 若需要 macOS 原生独显加速和显卡物理输出，可用 RX 6600 验证整卡直通。Navi 23 属于 RDNA 2，常见 ID 为 `1002:73ff`。[Dortania 的兼容表](https://github.com/dortania/GPU-Buyers-Guide/blob/master/modern-gpus/amd-gpu.md#L19-L39)列出 RX 6600 和 6600 XT 从 Monterey 12.1 起受支持。macOS 驱动支持与 PCIe 复位能力要分别验证。OCuLink 提供 PCIe 链路，本身不补充 FLR。

与常需专用复位序列的部分 Vega、Navi 10 卡相比，RX 6600 有不用额外复位模块即可多次复用的证据。公开个案没有可比较的故障率，也没有覆盖这台主机、扩展坞和具体显卡的组合。

- **正例。** [一位 PVE 用户](https://forum.level1techs.com/t/amd-or-nvidia-gpu-passthrough-for-qemu-kvm-virtio/187765)在 Windows 与 macOS 虚拟机之间多次切换、重启，未额外装 `vendor-reset`。macOS 睡眠唤醒曾无显示，停开 VM 后仍可复用卡。[另一例 PVE + Sonoma](https://forum.level1techs.com/t/vfio-passthrough-in-2023-call-to-arms/199671?page=14)确认可直通，未给出循环次数。
- **反例。** 有 [ASRock RX 6600 重启故障](https://forum.proxmox.com/threads/looking-nvidia-gpu-for-passthrough.149041/)和 [PVE 上 Arch Linux 客户机关机后须重启宿主](https://forum.proxmox.com/threads/proxmox-requires-full-reboot-after-shutting-down-vm-with-pci-passthrough.101552/)的报告。两例均不足以断言所有 Navi 23 都有同一种硬件缺陷。
- **已有内核修复的特例。** [Linux 提交 `a26ec190`](https://github.com/torvalds/linux/commit/a26ec190925733dd205507493e936e59dbcd2b19)确认，音频功能启用且经过运行时省电时，Navi 23 从 `amdgpu` 交给 `vfio-pci` 可能因 ArmD3 未同步记录 BACO 低功耗状态而退出失败（跟踪中 `baco_exit ret=-524`），继而在总线复位后失联。故障可早于客户机代码运行。对照上游稳定版 [7.3.6](https://github.com/gregkh/linux/blob/v7.3.6/drivers/gpu/drm/amd/pm/swsmu/smu11/smu_v11_0.c#L1421-L1427) 和 [7.3.7](https://github.com/gregkh/linux/blob/v7.3.7/drivers/gpu/drm/amd/pm/swsmu/smu11/smu_v11_0.c#L1421-L1443)，后者已含修复。PVE 应核对实际运行的内核包与回移补丁，单凭“7.3”不能判断。

### 直通时的检查顺序

1. 关机断电后接好坞、线材和显卡供电，测试期间保持供电稳定，[不热插拔](https://device.report/m/64270f5378dff672f985ead1bab35714eb9ebca014d35bd1d807ce46eb66fccf.pdf#page=4)。用 `lspci -Dnnk`、`lspci -t` 和第 5 节的只读步骤核对独显及同卡音频的 PCI 地址、IOMMU 分组、上游桥和可用复位方法。若总线复位会连带宿主磁盘或其他在用设备，先解决拓扑问题。
2. 在独立的直通配置中按 [PVE 文档](https://github.com/proxmox/pve-docs/blob/master/qm-pci-passthrough.adoc#L295-L349)使用 q35、OVMF 与 PCIe，核实显卡支持 UEFI。将显卡及其 HDMI/DP 音频一起交给同一 VM。专用卡优先在启动时按实际设备精准绑定 VFIO，避免反复与 `amdgpu` 交接。保留 780M 给宿主，勿全局屏蔽 `amdgpu` 或误绑同 ID 的其他音频设备。不要同时让 Reims 选用已直通的卡。
3. 首次启动就黑屏，先核对 macOS 版本、显卡输出与 EFI。[Ventura 个案](https://forum.proxmox.com/threads/ventrua-on-proxmox-with-gpu-passthrough-couldnt-alloc-class-applekeystoretest.128073/)在 Lilu / WhateverGreen 环境加入客户机 OpenCore `boot-args` 的 `agdpmod=pikera` 后恢复显示。它只处理显示策略，无法修复 FLR。若首次正常、第二次失败，再比对 VFIO、D3、PCIe AER 和音频功能的日志。
4. **默认不加复位模块、同名 kext 或特殊复位参数。** 有明确 D3 恢复异常时，先核实内核修复和绑定顺序，再考虑在维护窗口单独对照 [`vfio-pci.disable_idle_d3=1`](https://github.com/torvalds/linux/blob/v7.3/drivers/vfio/pci/vfio_pci.c#L48-L51)。它影响所有由该驱动管理的空闲设备，可能增加功耗，不能代替上述 BACO 修复。`iommu=pt` 和 ACS override 都不会让硬件获得复位能力，后者[可能削弱隔离保障](https://forum.proxmox.com/threads/2-devices-passthru-doesnt-work.98196/)。

若计划给当前 Reims VM 额外加 VFIO 设备，也要单独测试。[开放的 #213](https://github.com/steelbrain/reims-vgpu/issues/213) 报告 Linux 7.3、RX 6700 XT RADV 上混用直通 USB 控制器时，图形初始化触发 `vfio: DMA mapping failed (-14 Bad address)`，QEMU 退出。该报告没有验证 RX 6600 或 780M 的二次复位。

## 5. 在本机验证 `mac` 是否能稳定重启

以下是**待执行的本地验收步骤**。在 PVE 本机图形会话（labwc 的 foot）用管理 `mac` 的普通账号和 Bash 操作。只读查询可在运行时执行。涉及 VM 状态变更的步骤请先备份、保存工作，等安装器全部完成。不要用 `qm reset` 操作这台由 `reims-ctl` 管理的 VM。

### 5.1 确认执行的版本和实际渲染设备

```bash
test_start=$(date '+%F %T')
uname -r
pveversion -v | grep -E '^(proxmox-kernel-|pve-manager:|pve-qemu-kvm:)'
reims-ctl --version
reims-ctl gpus
reims-ctl show mac | grep -E '^[[:space:]]+(state|warning|graphics|gpu|disk|logs)[[:space:]:]'
lspci -Dnnk -d 1002:15bf
vulkaninfo --summary | grep -Ei 'vendorID|deviceID|deviceName|driverName|driverInfo'
```

期望 `15bf` 的 `Kernel driver in use` 为 `amdgpu`，Vulkan 对应 `0x1002 / 0x15bf` 及 RADV，`graphics` 为 Reims。`gpus` 只列候选，实际 GPU 以本轮 QEMU 日志的 [`the library's GPU is Vulkan device`](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-vulkan/src/device_choice.rs#L438-L449) 为准。出现 llvmpipe 候选不代表正在软件渲染。接入独显后尤其要复查，自动选择可能优先独显。PVE 自带的 QEMU 包版本也不能代表 Reims 的 QEMU 版本。

```bash
bdf=$(lspci -Dn -d 1002:15bf | awk 'NR==1 {print $1}')
if [[ -n "$bdf" ]]; then
  gpu="/sys/bus/pci/devices/$bdf"
  lspci -Dvv -s "$bdf" | grep -E 'FLReset[+-]|Kernel driver in use|access denied'
  readlink "$gpu/driver"
  readlink "$gpu/iommu_group"
  if [[ -r "$gpu/reset_method" ]]; then cat "$gpu/reset_method"; fi
fi
```

只在唯一匹配时使用上面的首个 PCI 地址。核对 RX 6600 时在另一终端按实际 ID 和地址检查显卡及音频。`access denied` 或未显示字段只能说明读数不足。[`reset_method`](https://github.com/torvalds/linux/blob/v7.3/Documentation/ABI/testing/sysfs-bus-pci#L139-L164)列出内核启用的复位方法及顺序。**只读能力，不写 `reset` 或 `reset_method`，不解绑正在使用的 GPU。** 甚至读取 debugfs 的 [`amdgpu_gpu_recover`](https://docs.kernel.org/gpu/amdgpu/debugfs.html#amdgpu-gpu-recover) 也会主动复位 GPU，不能用作状态查询。

### 5.2 观察本轮 QEMU 与内核

虚拟机原本运行时直接观察。若已正常关机且未挂起，可用 `reims-ctl start mac --env REIMS_VGPU_LOG=info` 开始一轮。该[环境覆盖只用于这一次启动](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/src/cli.rs#L129-L134)。[默认日志级别](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/src/qemu.rs#L440-L468)可能隐藏对象计数，缺这行不能判失败。

```bash
vm_dir=$(reims-ctl list --json | python3 -c '
import json,sys
print(next(v["dir"] for v in json.load(sys.stdin) if v["name"] == "mac"))')
qpattern="library.s GPU is|device was reset|reset wait|device[ _-]?lost|GPU (has )?stopped|GPU device stays|release was refused|fatal:|went on without|refused the pin|out.of.memory|timeout|timed out"
reims-ctl logs mac -n 500 | grep -Ei "$qpattern"
if [[ -n "$vm_dir" ]]; then
  tail -n 0 -F "$vm_dir/logs/qemu.log" | grep --line-buffered -Ei "$qpattern"
fi
```

建议另开一个终端做启动和关机。`Ctrl+C` 结束上面的日志跟踪，再在原终端查询内核。每次启动会[轮换 QEMU 日志](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/src/runtime.rs#L2391-L2416)，重开前先看上一轮的错误。若怀疑漏行，去掉筛选查看故障前后的完整片段。日志仅限本机查看，分享前移除身份、网络、路径和凭据等信息。

```bash
journalctl -k -b --since "$test_start" --no-hostname -o short-iso |
  grep -Ei 'amdgpu.*(fault|timeout|reset|recover|vcn|hang)|amdgpu_job_timedout|ring .*timeout|GPU reset|VM_L2_PROTECTION_FAULT|vfio[-_]pci.*(reset|fail|D3|not ready)|AER:|IOMMU.*fault|AMD-Vi:.*(fault|timeout)|oom-kill|Out of memory|Killed process'
```

如无权查看内核日志，仅对 `journalctl` 使用有权限的账号。若宿主已经重启且保留持久日志，另查 `journalctl -k -b -1 --no-hostname`。对齐时间与 PCI 地址，检查是否出现 `GPU reset succeeded`、`failed`、进程被 OOM 杀掉或 PCIe 链路错误。即使显示恢复成功，发生过 GPU 超时也应单独记录。

### 5.3 每轮采样与通过条件

在设置了 `bdf` 和 `gpu` 的同一个 Bash 终端定义函数。它每次从 [Reims 的 VM 列表](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/src/cli.rs#L2424-L2464)重新取当前 PID，避免把新进程的内存与旧进程混为一谈。

```bash
sample_mac_gpu() {
  local pid field
  date '+%Y-%m-%dT%H:%M:%S%z'
  reims-ctl show mac | grep -E '^[[:space:]]+(state|warning|gpu)[[:space:]:]'
  pid=$(reims-ctl list --json | python3 -c '
import json,sys
print(next((v.get("pid") or "" for v in json.load(sys.stdin) if v["name"] == "mac"), ""))')
  if [[ "$pid" =~ ^[1-9][0-9]*$ ]]; then
    ps -p "$pid" -o pid=,lstart=,rss=,comm=
    grep -HE '^drm-(driver|pdev|client-id|memory-(vram|gtt)|resident-(vram|gtt)):' \
      /proc/"$pid"/fdinfo/* 2>/dev/null || true
  fi
  awk '/^(MemAvailable|SwapFree):/' /proc/meminfo
  if [[ -n "$bdf" && -d "$gpu" ]]; then
    for field in mem_info_vram_used mem_info_gtt_used; do
      if [[ -r "$gpu/$field" ]]; then
        printf '%s = %s bytes\n' "$field" "$(cat "$gpu/$field")"
      fi
    done
  fi
}
sample_mac_gpu
```

先记一份停机基线，再固定分辨率、应用和其他 GPU 负载。每次登录后做相同的窗口动画和短时 3D 操作，退出测试应用，空闲 60 秒后运行 `sample_mac_gpu`。在 macOS 终端用 `sysctl -n kern.boottime` 比较启动时间，用 `system_profiler SPDisplaysDataType | grep -Ei 'Metal|Reims|Radeon'` 辅助确认显示加速。以下轮数是建议的初筛规模。

| 操作 | 建议次数 | 应看到的结果 |
|---|---:|---|
| 安装器自动重启 | 随安装流程 | 等下一安装阶段或设置助理出现。不要因短时黑屏强制断电。确认装完后再 `reims-ctl eject mac`，下一次完整停开生效。 |
| macOS 苹果菜单“重新启动” | 5 | 客户机启动时间更新，QEMU PID 及启动时间通常不变。每轮能登录、画面持续响应，Metal 工作正常。 |
| 菜单“关机”或 `reims-ctl stop mac --timeout 0`，确认 `stopped` 且旧进程退出，再 `reims-ctl start mac` | 3 | 停机后采样一次。下次出现新 QEMU 进程、同一目标 GPU，客户机重新启动。`--timeout 0` [无限等待正常关机](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/src/cli.rs#L149-L159)，避免超时被强制断电。 |
| 可选，`reims-ctl suspend mac` 成功后 `reims-ctl start mac` | 2 | 先看到 `suspended`，原进程退出。恢复时 QEMU 是新进程，客户机应回到原会话，窗口及工作状态保留。若拒绝保存，按第 3 节查限制。 |

**通过标准。** 无需重启宿主、切换驱动或强关 VM，每轮能恢复交互和渲染，未出现新的设备丢失、GPU 超时、复位失败或 OOM。基线通过后，再单独加入日常视频播放、录屏或导出负载。每次只改变一项，遇到异常停止加压。RX 6600 直通可复用重启和关机两组判据，改查对应 VM 的 QEMU 进程、独显物理输出和同卡音频。不要照搬 Reims 的对象日志和挂起步骤。

**怎样判断泄漏。** [Linux 版 QEMU 从启动起就持有客户机 RAM](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/known-issues.md#L686-L699)，共享图形池保留约 64 MiB 备用，闲置约 5 秒才归还多余部分。上游集显测试中额外图形内存曾达 2.5 GiB，实际用量可以更高。`ps` 的 RSS 以 KiB 计，[VRAM / GTT](https://docs.kernel.org/gpu/amdgpu/driver-misc.html#gpu-memory-usage-information) 是整卡计数，780M 还与系统共享内存。三者不能直接相加。[DRM fdinfo](https://docs.kernel.org/gpu/drm-usage-stats.html) 按设备和 `drm-client-id` 去重，缺字段时跳过。预热后同一负载的空闲用量逐轮上升且不趋稳、可用内存持续下降或开始换页，才值得跟踪。若旧 QEMU 退出后回落，优先查进程内缓存或残留对象。若仍持续增长，同时查其他 使用 GPU 的进程和内核驱动。

**发生故障时。** 先记操作、轮次、时间、进程状态和首条错误。只有本地窗口黑屏时可试 `reims-ctl view mac` 检查显示路径。确认设备丢失后优先正常关机再启动。若每次启动都丢失，可在已正常关机的 x86 虚拟机上临时 `reims-ctl set mac --graphics vmware-svga` 取回文件，关机后用 `reims-ctl set mac --graphics reims-vgpu` 恢复。此[软件显示模式](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/known-issues.md#L1063-L1076)没有 Metal 加速，macOS 13 起可能收不到系统更新。宿主 GPU 持续不可用时先保护其他业务，再安排宿主重启。

## 6. 实机验收记录（UM780 XTX）

已于 2026-12-26 在实机 Minisforum UM780 XTX（PVE 9.1.1 / `7.3.11-1-pve` / Mesa `25.0.7` RADV `1002:15bf` / `reims-vgpu 2026-12-25.481482c` / macOS `26.7.5` / `12 vCPU` / `10 GiB RAM` / `320 GiB APFS` / `--borderless true --wireless true`）上完成实测：

- **物理能力读数**：`0000:c6:00.0` 当前驱动为 `amdgpu`，`FLReset-`，`reset_method` 为 `bus`，`iommu_groups/20`。
- **2 次完整关机 → 冷启动**：关机基线 `MemAvailable` 约 `12.9–13.0 GiB`、VRAM 约 `193–199 MB`、GTT 约 `23–27 MB`；冷启后 `MemAvailable` 约 `2.02–2.03 GiB`，均正常恢复无边框画面、`Metal 3` 与 `RFB 003.889`，零内核或 GPU 错误。
- **连续 3 次客户机重启（`sudo reboot`）**：3 轮期间宿主 QEMU PID 保持 **同一进程不变**，客户机 `kern.boottime` 逐轮更新，每次 `reims-vgpu` 复位等待 **`0.0 ms`**、`0 objects of 0 contexts dropped`，`MemAvailable` 稳定在 `1.89–1.99 GiB`，`Metal 3` 与截图均正常，零 `ERROR_DEVICE_LOST`、零 `refused the pin`、零 `amdgpu` 超时。
- **真实 PVE 整机冷重启发现并修复的竞态问题**：首次整机冷重启时，`labwc` 的 `autostart` 过早启动且环境中存在 XWayland `DISPLAY`，SDL3 自动选择 `x11`（XWayland）驱动后在 `window shown: display 0` 瞬间触发 `reims-vgpu.ui` 段错误（`segfault at 8`）。对比此前 4 次全部成功的启动日志均使用原生 `SDL's wayland driver`。
  - **修复**：执行 `reims-ctl set mac --env SDL_VIDEO_DRIVER=wayland`，并在 `labwc/autostart` 中增加 `unset DISPLAY`、`export SDL_VIDEO_DRIVER=wayland` 与 3 秒启动等待。
  - **复测结果**：第二次真实 PVE 整机冷重启后，PVE 约 24 秒恢复在线，`labwc` 自动以原生 `wayland` 驱动无边框全屏拉起 macOS `26.7.5`（`Swap: 0 MiB used`、`MemAvailable: 1289 MiB`），`Metal 3`、屏幕共享（`5900`）、SSH（`2222`）、Bonjour 与 HDMI 音频（`vol: 1.00`）全部无人值守就绪，**零 segfault / 零 `amdgpu` 复位 / 零 OOM**。

> 注：在 16 GB 物理内存（Linux 可见约 `13.4 GiB`）机型上分配 `10 GiB` 给客户机时，启动日志会提示宿主剩余可用内存约 `1.5 GiB` 的非致命警告。实测空载与 3 轮重启未发生 OOM；若需在宿主并行运行重负载服务，可回调至 `8G`。
