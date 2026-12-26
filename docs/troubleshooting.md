# UM780 XTX 排障手册

先分清故障位置。以下 `reims-ctl`、图形和音频命令都在专用用户的会话执行。主机内核、软件包和 systemd 系统单元操作由管理员执行。示例 VM 名为 `mac`，自定义名称时请替换。

| 现象 | 先查什么 |
| --- | --- |
| 安装了内核，仍提示不兼容 | 查 `uname -r`，核对运行中的内核和设备访问权。 |
| 能启动但窗口没有出现 | 先 `list`、`show` 和截图。能截图时优先查显示会话。 |
| 有画面但 CPU 占用很高 | 对比 `gpus` 枚举结果和 `show` 的实际 GPU，排除 llvmpipe。 |
| 按键留在客户机或被宿主抢走 | 区分 SDL 抓取、labwc 快捷键和 VT 切换。 |
| 有画面无声音 | 先让宿主的 PipeWire 输出到正确设备，再检查 VM 后端。 |
| 屏幕共享能连上认证但黑屏/无画面 | 不要仅用 `launchctl` 启用；在 macOS 图形界面重开关「共享 → 屏幕共享」以写入 TCC 权限。 |

## 屏幕共享能认证但无画面（TCC 权限缺失）

在 macOS Sequoia / Tahoe 上，若仅通过 SSH 执行 `sudo launchctl enable/bootstrap system/com.apple.screensharing` 开启服务，TCP `5900` 端口会正常监听且 RSA-SRP 认证可通过，但 `screensharingd` 与 `ScreensharingAgent` 不会获得系统写入的 TCC 授权，表现为客户端黑屏、卡在连接中或仅可观察。

排查时可在客户机内检查系统日志（在 zsh 下请使用 `/usr/bin/log`）：

~~~bash
/usr/bin/log show --last 2m --info \
  --predicate 'process == "screensharingd" OR process == "ScreensharingAgent" OR (subsystem == "com.apple.TCC" AND eventMessage CONTAINS "com.apple.screensharing")'
~~~

若日志出现 `screenCapture flag 0  postEvents flag 0`、`Service kTCCServiceScreenCapture does not allow prompting; returning denied` 或 `did not find surface for display`：

1. 在 macOS 桌面打开「系统设置 → 通用 → 共享」。
2. 确认「远程管理」为关闭状态（避免端口/服务冲突）。
3. 将「屏幕共享」开关**关闭再重新打开**（若原本关闭则直接打开），在弹窗中输入管理员密码完成授权。
4. 点击右侧 `(i)` 按钮确认「允许访问」包含当前管理员或目标账户。
5. 重新连接后复核日志：应出现 `screenCapture flag 1  postEvents flag 1`、`Auth Right: Allowed (System Set)`，且不再报 `did not find surface`。

## 内核和设备权限

**低于 Linux 7.2 时停止启动 reims-vgpu 图形设备。** QEMU 用 memfd 提供客户机内存，可能由大 folio 支撑。旧版 udmabuf 构造的 scatterlist 可含越过单页的偏移，amdgpu 导入时可能绑定错误物理页，导致客户机内存被覆盖。[内核提交 `5bf888673e0d`](https://github.com/torvalds/linux/commit/5bf888673e0d) 改用 `sg_alloc_table_from_pages()`。上游 [runtime.rs](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/src/runtime.rs#L999-L1016) 将运行内核版本下限定为 7.2。不要绕过版本检查或用降低分辨率代替内核修复。

~~~bash
pveversion
uname -r
apt-cache policy proxmox-kernel-7.3
proxmox-boot-tool kernel list
ls -l /dev/kvm /dev/udmabuf /dev/dri/renderD*
~~~

- PVE 9 的 `proxmox-kernel-7.3` 是 [opt-in 内核](https://forum.proxmox.com/threads/opt-in-linux-7-3-kernel-for-proxmox-ve-9-available.187665/)。若没有 Candidate，在 WebUI 的仓库页核对适用的 trixie 仓库和订阅配置。上游公告最初列出 no-subscription 和 pve-test，具体以所在节点当前索引为准。先用 `apt-get update` 排除源错误。不要为了安装一个包盲目切换整机更新通道。
- 已安装而仍运行旧内核时，请检查是否固定了旧的启动项。维护窗口内重启，核实存储、网卡、ZFS、直通设备和 iStoreOS。发生回归时从引导菜单选回原先可用的内核。请保留 PVE 默认内核和旧启动项，先恢复服务，再处理 7.3 的兼容问题。
- 缺少 `/dev/kvm` 时检查 BIOS 的 SVM 和 `kvm_amd`。缺少 `/dev/udmabuf` 时由管理员尝试 `modprobe udmabuf`，核实内核配置及 `journalctl -k -b`。若每次重启都需要加载，可在 `/etc/modules-load.d/` 的独立配置中放一行 `udmabuf`。
- 有节点却打不开时，在目标账号下执行 `id` 和 `reims-ctl doctor`。常见归属为 `kvm` 和 `render`，修改组后需要重新登录。只有设备确实仅 root 可用时，才考虑按[上游安装器](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/scripts/install-ctl.sh#L709-L729)配置针对 udmabuf 的 udev 规则，限制为 `kvm` 组读写。不要把设备开放给所有用户。

## Radeon 780M、RADV 和软件渲染

~~~bash
lspci -nnk -d 1002:15bf
vulkaninfo --summary
reims-ctl gpus
reims-ctl show mac
~~~

1. 核显的 `Kernel driver in use` 应为 `amdgpu`。Vulkan 的 AMD 设备应有 `vendorID = 0x1002`、`deviceID = 0x15bf`，对应 RADV。名称也可能带 Phoenix 或 GFX 编号。llvmpipe / lavapipe 是 CPU 软件实现。能同时枚举到它和硬件驱动很常见，只有实际选择了 CPU 或仅剩软件设备时才需要修复。
2. `gpus` 在没有 GPU 时仍可能成功退出。查看它列出的序号与 ID。04 会按唯一匹配的 ID 取序号；若多张卡同 ID，按 PCI 位置辨认后设置 `VM_GPU`。自动选择通常优先独显，指定设备消失时上游也可能回退，须复核 `show` 和启动警告。
3. 指定已有 VM 的 GPU 时，`--gpu` 接受从 1 开始的编号、唯一匹配的名称、Vulkan ICD JSON 文件或 `auto`。**设备 ID 要通过下方的 Mesa 变量传入**。优先选择一种方式，避免互相覆盖。

~~~bash
# 仅当 gpus 的第 2 项确为目标卡时使用
reims-ctl set mac --gpu 2
# 或恢复自动选择，再用上游文档给出的 ID 指定目标
reims-ctl set mac --gpu auto --env MESA_VK_DEVICE_SELECT=1002:15bf
# 取消额外变量
reims-ctl set mac --env MESA_VK_DEVICE_SELECT=
~~~

检查 shell 与 VM 中残余的 `VK_DRIVER_FILES`、`VK_ICD_FILENAMES`、`MESA_VK_DEVICE_SELECT`、`DRI_PRIME`、`VK_LOADER_DEVICE_SELECT`，它们可能限制可见设备。此版上游没有要求为 780M 全局启用 `RADV_DEBUG` 或 `RADV_PERFTEST`。参阅[多显卡说明](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/known-issues.md#with-several-gpus-a-vm-can-get-the-slower-one)及[设备选择源码](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-vulkan/src/device_choice.rs)。

视频编解码另走 VA-API。通过 `ls -l /dev/dri/by-path/` 找出这一块 GPU 的 render 节点，再用 `vainfo --display drm --device "$RENDER_NODE"` 检查，其中 `RENDER_NODE` 由你设为实际路径。VA-API 正常不代表客户机已启用 Metal，仍需在 macOS 内用「系统信息」和实际应用核实。

## 窗口、键盘和黑屏

先在 labwc 的 foot 里检查。若当前在管理终端，先用 `list` 确认没有重复运行的 VM。

~~~bash
printf 'session=%s wayland=%s runtime=%s\n' "$XDG_SESSION_TYPE" "$WAYLAND_DISPLAY" "$XDG_RUNTIME_DIR"
reims-ctl list --json
reims-ctl show mac
reims-ctl screenshot mac --display 0 --output "$HOME/mac-screen.png"
wayland-info | grep -E 'zwp_keyboard_shortcuts_inhibit_manager_v1|wp_fifo_manager_v1|wl_output'
cat "$HOME/.local/state/um780-reims/autostart.log"
~~~

**进不了 labwc**　由管理员检查 `systemctl cat getty@tty1.service`、`journalctl -b -u getty@tty1.service` 和家目录挂载。03 只在本机 tty1 的交互式 Bash 登录时执行。确认账号使用 Bash，`loginctl user-status "$REIMS_USER"` 能看到会话，且 labwc 能访问 DRM 设备。退出合成器后留在 tty1 的 shell，可再次运行 `labwc` 或退出该登录会话。旧的 tty1 登录不会因 `daemon-reload` 自动重启。

**能截图但机身输出没窗口**　上游先探测 GPU 能否向 Wayland 表面呈现。若只能向 X11 呈现则尝试 X11；两者都不可用时可能继续无窗口运行。即使 `WAYLAND_DISPLAY` 存在，在缺少 fifo-v1 且 XWayland 可用的环境，SDL 3.4.22 也可能走 XWayland。检查是否从无图形会话启动、是否用了 `--headless`，以及桌面是否在 VM 启动后退出。先用 `reims-ctl view mac` 查看并正常关机，再从本机 foot 试一次原生 Wayland。

~~~bash
reims-ctl set mac --logs true --log-level info
reims-ctl start mac --env SDL_VIDEO_DRIVER=wayland
# 查看默认位置，若使用独立目录则以 list --json 的 dir 为准
grep -Ei 'Vulkan device|SDL|Wayland|keyboard|grab' \
  "$HOME/.local/share/reims-ctl/vms/mac/logs/qemu.log" | tail -60
reims-ctl set mac --logs false
~~~

`start --env` 仅覆盖本次启动，`set --env` 才会保存。SDL3 变量名是 `SDL_VIDEO_DRIVER`。不建议全局强制驱动。`--headless` 会在 QEMU 侧设置 `REIMS_VGPU_WINDOW=0`。`set mac --borderless true` 对应 `REIMS_VGPU_WINDOW_BORDERLESS=1`。可通过 `set mac --refresh-rate 60` 限定刷新率，`auto` 恢复自动。多屏可试 `set mac --env REIMS_VGPU_WINDOW_SCREENS=1,0` 交换宿主屏幕索引，索引从 0 起，普通 Wayland 窗口的位置由合成器决定。`--resolution` 是初始尺寸，全屏或拖动后客户机分辨率可随窗口变化。

**按键被抢**　Linux 窗口获得焦点即通过 `SDL_SetWindowKeyboardGrab` 请求抓取。原生 Wayland 依赖 keyboard-shortcuts-inhibit，XWayland 使用 X 键盘抓取。上游测试涉及 KWin 和 cosmic-comp，不能据此保证每个 labwc 版本都支持协议。Debian 13 的 labwc 0.8.3 有单独的 [ToggleKeybinds](https://github.com/labwc/labwc/blob/0.8.3/docs/labwc-actions.5.scd) 机制。

- Ctrl + Alt + Enter 切换全屏，不改变键盘抓取。Ctrl + Alt + Super 将抓取还给宿主，切回 VM 后会重新申请。普通鼠标可自由移出窗口，游戏的相对指针锁也可用释放键解除。
- 如果 labwc 仍截获组合键，聚焦 VM 后用 Ctrl + Alt + K 切换当前窗口的宿主绑定。再次按它恢复。此操作和 reims 的释放键相互独立。
- 要退出，先正常关机并释放键盘，再按 Ctrl + Alt + Shift + Q 回到 tty1。若键位无响应，试 Ctrl + Alt + F2，或使用原有的管理入口。不要通过杀掉 QEMU 或反复重启 getty 来代替客户机关机。

实现依据见 [winsys.rs](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-window/src/winsys.rs)、[SDL 窗口](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-window/src/native/sdl_thread/sdl.rs)、[抓取和热键](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-window/src/grab.rs)及[窗口变量](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-vgpu-window/src/env.rs)。

## PipeWire 音频

~~~bash
systemctl --user status pipewire.socket pipewire-pulse.socket wireplumber.service
wpctl status
pactl info
aplay -l
reims-ctl audio-devices
~~~

先确认屏幕或接收机支持声音。选择 HDMI / DP 音频或 ALC256 模拟输出，用 `wpctl set-default "$SINK_ID"` 设为默认，`SINK_ID` 来自本次 `wpctl status` 的 Sinks 列表。用 `wpctl set-mute @DEFAULT_AUDIO_SINK@ 0` 解除静音。若提示没有用户总线，请回到同一账号的真实登录会话检查 `XDG_RUNTIME_DIR` 与 `dbus-user-session`，不要用 root 启动 PipeWire。

~~~bash
reims-ctl set mac --audio true --audio-backend pipewire --audio-output default
reims-ctl set mac --audio-input off       # 不需要麦克风时
reims-ctl set mac --audio-backend auto    # 恢复自动选择
~~~

示例为独立选择，修改后按需重启 VM。固定设备请用 `audio-devices` 给出的名称，不要把临时的 wpctl 编号当成设备名。用户服务日志可用 `journalctl --user -b -u pipewire -u pipewire-pulse -u wireplumber` 查看。

## 下载、版本与诊断

- 02 和 04 使用同一账号。查不到 VM 时先核对 `id`、`HOME`、`type -a reims-ctl` 和 `reims-ctl list --json`。不要以另一个账号重复创建。`doctor` 在已有图形 VM、当前 shell 却没有显示会话时可能仅报 `FAIL desktop session`，请在 foot 中复查其余项目。
- 已校验的 Linux x86_64 [夜版包](https://github.com/steelbrain/reims-vgpu/releases/tag/nightly-2026-12-25.481482c) 随附 QEMU、reims-util 和静态链接的 SDL3。实际依赖以 `$REIMS_DIR/THIRD-PARTY.txt` 为准。除 `libfdt1 libslirp0 libspice-server1`，精简 PVE 主机还要留意 GTK 3、GBM、epoxy、libusb、音频、Wayland 和 Vulkan 运行库。缺少命令时先看 `reims-ctl --version` 和各子命令的 `--help`。
- 上游的 [reims-ctl](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/crates/reims-ctl/Cargo.toml) 与 [reims-util](https://github.com/steelbrain/reims-util/blob/03cc8f5d2b0cadef7194bbbd1834c44615fff115/Cargo.toml) 都用默认特性的 ureq。[SOCKS 需要额外特性](https://docs.rs/crate/ureq/3.4.2)，因此启用代理时使用 [tinyproxy 的 SOCKS5 上游](https://manpages.debian.org/trixie/tinyproxy/tinyproxy.conf.5.en.html)。检查用户运行目录、`tinyproxy-bin` 和 `ss` 是否可用。代理无需写进 VM 的 `--env`。
- 在线恢复环境需要自己联网。若要使用完整离线安装包，示例为 `reims-ctl create mac-offline --macos 26.6.2 --offline --network false`，版本可用性取决于 Apple。按[上游安装说明](https://github.com/steelbrain/reims-vgpu/blob/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c/docs/using-reims-ctl.md)操作。完成后执行 `reims-ctl eject mac-offline` 和 `reims-ctl set mac-offline --network true`。
- 截图、`show`、日志和 `report` 可能暴露桌面内容、路径和设备身份。对外反馈前请先手动脱敏。回退 03 遇到配置漂移时，系统级自动登录会先撤销；再将私有修改与 `~/.config/um780-reims/display/` 中的 `.before`、`.last` 副本核对，保留自己的改动。

## 临时网线直连

仅适用于另一台 Mac 已通过「互联网共享」将上行网络共享给有线口，PVE 有独立、未入桥、没有地址且不由其他网络服务管理的闲置接口。若两个口都在使用，跳过本节。不要把管理接口、iStoreOS 的 WAN / LAN、存储或集群网络接入此工具。

在 root 管理终端先用 `ip -br link` 与 `ip -4 route` 核对实际接口和网段。下列为可替换的示例，地址须空闲且不能与 DHCP 租约、原有网段重叠。

~~~bash
export DIRECT_IFACE="<空闲网口名>"
export DIRECT_ADDRESS="192.0.2.4/24"
export DIRECT_GATEWAY="192.0.2.1"
export DIRECT_PROXY_IP=""
export DIRECT_DEFAULT=0
export DIRECT_METRIC=42000
./scripts/helpers/mac-direct-net.sh up
./scripts/helpers/mac-direct-net.sh status
ping -c 3 "$DIRECT_GATEWAY"
./scripts/helpers/mac-direct-net.sh down
~~~

- 默认只添加直连地址。若 Mac 的上游有可达代理，设置 `DIRECT_PROXY_IP=192.0.2.1` 后再执行 `up`。离开直连网段的代理仅增加一条经 Mac 的 `/32` 主机路由。SOCKS 服务和端口由对端提供，另在 02、04 传入 `SOCKS5_PROXY`。
- 仅当主机没有默认路由、确实要经 Mac 出网时才设 `DIRECT_DEFAULT=1`。工具只用 `ip ... add`，发现既有默认路由会拒绝该请求。DNS、转发、防火墙和持久网络配置均不修改。没有可用 DNS 时可先按 IP 检查网关。
- 使用 `down` 撤销本次记录的路由与地址。状态位于 `/run/mac-direct-net/`，不要在清理前删除状态或更换接口。出错后复查 `ip -4 route`，不要清空路由表。

可选 systemd 模板仅供手动启停。先结束上面的手工调试，再以 root 安装。将同一组实际参数按每行 `变量=值` 写入仅 root 可读的 `/etc/default/mac-direct-net`，省略 `export`，不要写凭据。

~~~bash
install -m 0755 scripts/helpers/mac-direct-net.sh /usr/local/sbin/mac-direct-net.sh
install -m 0644 configs/systemd/mac-direct-net.service /etc/systemd/system/mac-direct-net.service
systemctl daemon-reload
systemctl start mac-direct-net.service
systemctl status mac-direct-net.service
# 调试结束
systemctl stop mac-direct-net.service
~~~

该单元没有开机启用目标。可在环境文件中用 `DIRECT_HELPER` 覆盖助手的绝对路径，并相应修改安装命令。服务运行期间不要改接口名或状态目录。

## 裸机 nullarc 的三个案例

| 讨论 | 可以据此判断的范围 |
| --- | --- |
| [#3 · PhxBringup 未加载](https://github.com/luuumi-dev/nullarc/issues/3) | 有报告指出特定旧包的 IOKit 匹配只含 `1002:1900`，遗漏 `1002:15bf`。OpenCore 显示注入成功与驱动匹配硬件是两件事。此处 Linux 管理 780M，客户机看到 reims 虚拟设备。 |
| [#4 · 迷你主机外接显示](https://github.com/luuumi-dev/nullarc/issues/4) | 后续有人在另一机型上接管固件已点亮的单 HDMI 首屏。第二路输出和不同主板的显示链路仍需单测。该报告不能作为 UM780 XTX 双屏保证。 |
| [#30 · UM790 Pro HDMI](https://github.com/luuumi-dev/nullarc/issues/30) | 用户最初有 HDMI 画面但缺少玻璃效果和动态壁纸，后续又报告了改善。应把能点亮、桌面合成和动态内容分开验收。机器型号也不同。 |

本方案出现黑屏时，先按“客户机截图 → Vulkan 选卡 → SDL3 窗口 → labwc 和物理接口”的顺序定位。无需向 reims 的 OpenCore 盘混装裸机 nullarc 驱动。

[返回部署说明](../README.md) · [硬件档案](hardware-profile-um780-xtx.md)
