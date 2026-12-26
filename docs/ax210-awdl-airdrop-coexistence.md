# Intel AX210 (`iwlmvm`) 与 macOS 26.7.5 AirDrop/AWDL 共存方案

本文记录 **方案 C** 的设计与实测结论：在**不修改路由器信道**（保持现有 5 GHz 信道 48 / 160 MHz / WPA3-SAE）的前提下，让 Minisforum UM780 XTX 上的 Intel AX210（`8086:2725`，`iwlwifi` + `iwlmvm`）同时承载 **PVE 宿主机 Wi-Fi 上行** 与 **macOS 26.7.5 虚拟机原生 AWDL / AirDrop**，并通过多层硬化将固件崩溃与失联风险降到最低。

> **结论状态**：核心架构、硬化补丁与 macOS 26.7.5 驱动绑定已完成实机验证并通过代码与遥测终审（`PASS / GO`）。真实设备双向 AirDrop 文件传输仍待登录 macOS 图形桌面（启动 `sharingd`）后完成端到端验收，详见[测试边界与已知限制](#5-测试边界与已知限制)。

## 1. 测试环境基线

| 组件 | 配置 |
| --- | --- |
| 主机 | Minisforum UM780 XTX（AMD Ryzen 7 7840HS） |
| 宿主系统 / 内核 | Proxmox VE 9.1.1 / Linux `7.3.11-1-pve` |
| 无线网卡 / 驱动 | Intel AX210 / Killer AX1675x（`8086:2725`），`iwlwifi` + `iwlmvm` |
| 无线固件 | `89.2e78fa67.0 ty-a0-gf-a0-89.ucode`（`fw_restart=Y`，`bt_coex_active=Y`） |
| 宿主 Wi-Fi 上行 | 5 GHz 信道 48（5240 MHz / 160 MHz），WPA3-SAE，CN 监管域 |
| 蓝牙共享 | `reims-vgpu-bt-arbiter`（`8087:0032`），`REIMS_VGPU_BLUETOOTH_SETS=1` |
| 客户机系统 | macOS Tahoe `26.7.5 (25G450)` / Darwin `25.6.0` / `xnu-12377.161.15.702.20~3` |
| 上游基准 | `reims-vgpu` 提交 `89d1df9`（源码补丁见 [patches/README.md](../patches/README.md) 与 [reims-vgpu-89d1df9-ax210-awdl-26.7.5.patch](../patches/reims-vgpu-89d1df9-ax210-awdl-26.7.5.patch)） |

> **电源模式说明**：本轮实机压测期间内核运行参数为 `iwlmvm power_scheme=2`。`/etc/modprobe.d/iwlwifi-awdl.conf`（模板见 [iwlwifi-awdl.conf](../configs/modprobe.d/iwlwifi-awdl.conf)）已写入 `options iwlmvm power_scheme=1`、`options iwlwifi fw_restart=1 bt_coex_active=1`，将在下次 PVE 宿主重启后生效（避免经 SSH 热重载 `iwlmvm`）。

## 2. 架构与硬化补丁

### 2.1 纯 Rust NetworkManager D-Bus 预拆监听器

- 新增 `crates/reims-vgpu-awdl-radio/src/manager.rs` 与 `manager/bus.rs`，独立线程（`reims-vgpu.nm-watch`）直接连接 `/run/dbus/system_bus_socket`，无需外部 D-Bus crate 依赖。
- 仅在 `iwlmvm` 2.4 / 5 GHz 共存场景启用；**排除** 6 GHz 共存、热点、Wi-Fi 7（`iwlmld`）以及 MediaTek（`mt76`/`mt79`）。
- **状态机与零竞态预拆**：
  - 订阅 `StateChanged`、`PropertiesChanged`（`Device` 与 `Device.Wireless`）、`DeviceAdded`、`DeviceRemoved` 及 `NameOwnerChanged`（校验总线发送方与对象路径）。
  - 同步 RPC（`Client::call()`）期间收到的紧急信号立即处理并经非阻塞 `UnixStream` 唤醒主循环；`generation` 计数器配合 `pending_added` 跟踪正在读取的 `Deferred::Added` 设备，避免并发信号后发布陈旧快照。
  - 设备离开 `ACTIVATED (100)`、切换/失效 `ActiveAccessPoint` 或总线断连时立即锁存拆除并执行 **5 秒稳定期**（`SETTLE = 5s`）保护；重连期间对加入请求直接返回 `Report::Busy`（兼容旧版 `481482c` QEMU 的 5 秒 `Order::Join` 超时）。
- **严格线上类型与失败闭合**：
  - `bus::Value` 严格区分 `Byte`、`U32`、`Number`、`String`、`ObjectPath`、`Signature` 与 `Variant`，**禁止递归解包嵌套变体**；消息头与属性字典均仅解包一层 `Variant`。
  - 校验全部已识别信号与 RPC 回复的精确 D-Bus 签名（如 `StateChanged` 为 `"uuu"`、`PropertiesChanged` 为 `"sa{sv}as"`、`NameOwnerChanged` 为 `"sss"`、`DeviceAdded`/`DeviceRemoved` 为 `"o"`、`Properties.Get` 为 `"v"`、`GetDevices` 为 `"ao"`、`GetNameOwner` 为 `"s"`）。
  - 任何畸形信号、内层类型错误或嵌套变体均触发 `fail_and_resync()`：置断连、锁存拆除、唤醒主循环并重同步。
- **隐私日志**：不记录 SSID、BSSID 或 AP 对象路径；日志模板已同步至 `crates/reims-ctl/src/logs/wireless/lines.txt`。

### 2.2 MCC 跳频预算与全路径崩溃熔断

- **MCC 跳频预算（`HopBudget`）**：15 秒最小驻留、15 秒最小切换间隔、60 秒滑动窗口最多 3 次切换、切换失败/回滚后 60 秒冷却、每次拆除后 10 秒重建冷却；同时对 `iwlmvm` 禁用主动打断宿主扫描的 `stop_searches()`。
- **能力探测与重建冷却解耦**：`place()` 新增 `for_join` 参数，使首次成功试探（`Found::Can`）后的 `--check` 仍能正确报告支持能力，同时继续对实际 `Order::Join` 硬件重建强制执行 10 秒冷却。
- **全路径延迟 `devcoredump` 监测与永久熔断**：
  - `InUse.dumps` 改为 `Option<BTreeSet<OsString>>`；`TrialWatch` 在试探（含成功、取消、异常中止）、`Radio::make()` 失败、建链后撤销、普通客户机离开（`give_back()`）及恢复探测（`ask_after()` 及其启动失败）**全部路径**保留操作前 dump 基线并合并旧 `doubt`，避免延迟 dump 逃逸为下一次基线。
  - `memory.rs` 保护全部永久排除记录（`Lost`/`Hung`）：16 槽位全为永久记录时 `begins()` 返回 `false` 拒绝新试探；第 17 条永久记录不覆盖旧永久记录且跨读写持久化保留。

### 2.3 最小权限账号与原子状态迁移

- 经典 `dbus-daemon` 在 PVE 上会拒绝 `DynamicUser=yes`（`Transport endpoint is not connected`），因此 `bluetooth_sharing.rs` 改为静态锁定系统账号 `reims-awdl`（`--system --user-group --no-create-home --shell /usr/sbin/nologin`，不加入 `netdev`）。
- 若宿主机已存在 `reims-awdl`，安装脚本严格校验其 UID 非 0、主组为 `reims-awdl` 且 Shell 为 `nologin`/`false`。
- `reims-vgpu-awdl-radio.service` 保留精确 `KEEPS_OFF` 声明行，并显式配置 `StateDirectoryMode=0700` 与 `UMask=0077`；`keep_checked()` 写盘前显式设定 `0o600`。
- 旧软链接 `/var/lib/reims-vgpu-awdl-radio -> private/reims-vgpu-awdl-radio` 迁移采用**两阶段暂存 + 事务回滚**：以独立 `test` 语句校验 `readlink -f` 解析非空且精确匹配预期目标（规避 `set -e` 下 `&&` 短路绕过），在 `$kept.new` 完成拷贝与属主设置后再切换，失败时在重新启用旧单元前自动还原原软链接并清理暂存残留。
- 安装说明（`WHAT_WITH_AIRDROP`）已同步更新，如实说明实验性 Intel `iwlmvm` 2.4/5 GHz 共存行为。

### 2.4 macOS 26.7.5 `ReimsWlanAwdl.kext` 适配

- 在 `guest/wlan/src/RwlnBuild.hpp` 的 `#elif RWLN_AWDL && RWLN_MACOS >= 26` 分支补充 `"xnu-12377.161.15.702.20~3"`（对应 macOS `26.7.5 (25G450)`，与 `26.6.2–26.7.5` 的 `IO80211Family`/`IOSkywalkFamily` 类型哈希一致），并补充正向与负向（`~30`）构建测试。
- 使用本机 Xcode（需同时指定 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` 与 `SDKROOT=.../MacOSX26.2.sdk` 以避开 CLT 27.2 SDK 的 `tapi` 报错）编译 `ReimsWlanAwdl.kext`（可执行文件为 `Contents/MacOS/ReimsWlan`，SHA-256 `87ff6a961a00813fabf5a28a0b4657b35cb82948931d1fabd30b1251c2e4b39f`），通过 `guest/wlan` 全部 22 套原生测试、`signing_test`（13 checks）、`layouts_check`（41 checks）、`plutil -lint`、`nm -u` 洁净检查。
- 由于 `reims-ctl` 启动时会用内置 `guest/prebuilt/` 覆盖 `opencore.qcow2` 中的驱动，已将新 kext 暂存至 `guest/prebuilt/ReimsWlanAwdl.kext`，更新 `guest/prebuilt/set.toml`，并同步更新 `guest/prebuilt/sources.toml` 与 `guest/prebuilt-arm64e/sources.toml`（两项 `guest/tools/prebuilt.py check` 均退出 `0`）。

## 3. 自动化与实机压测结果

### 3.1 代码与构建检查

| 检查项 | 结果 |
| --- | --- |
| `cargo clippy -p reims-vgpu-awdl -p reims-vgpu-awdl-radio --all-targets -- -D warnings` | 通过（0 警告 / 0 错误） |
| `cargo test -p reims-vgpu-awdl -p reims-vgpu-awdl-radio` | `112` + `156` 通过，0 失败 |
| `cargo test -p reims-vgpu-awdl-radio --features testkit` | `156/156` 通过 |
| `cargo test --manifest-path crates/reims-ctl/Cargo.toml -- wlan_builds bluetooth_sharing airdrop logs::wireless::lines` | `34/34` 通过 |
| `guest/tools/prebuilt.py check`（x86-64 / arm64e） | 通过（43 文件 / 19 文件，569 源文件） |
| `git diff --check`（补丁范围） | 通过 |
| 发布版 `reims-vgpu-awdl-radio` 确认不含 `testkit` | 通过 |

### 3.2 实机压测（ch 48 / 160 MHz，`power_scheme=2`）

| 压测项 | 关键指标 | 固件/异常 |
| --- | --- | --- |
| **Suite 1**：20 轮信道 6 启停 + 并发 `ping 0.2s` 与 HTTP | `20/20` 成功加入信道 6；ping `1644/1644`（0 丢包，min `1.03` / avg `8.37` / max `93.80 ms`）；HTTP `323/323`（0 错误）；`rvg-awdl*` 全清理 | `devcoredump=0`，`dmesg` 固件报错 `0`，`cards=can` |
| **Suite 2**：信道 `6 -> 149 -> 6` 切换（16 s 驻留） | `HOP_RC=0`，两次切换正常，捕获 21 帧周边节点帧，0 拒绝/未发 | `devcoredump=0`，`dmesg` 固件报错 `0`，`cards=can` |
| **Suite 3**：90 s `stay` 下触发 `rescan` + 主动 `nmcli con up` 重连 | `rescan` 期间零断连；测试重连时日志观测到 NM 预拆在进入 state `30` 前完成，随后进入 5 s 稳定期（`Some(Busy)`）并自动恢复至信道 6，捕获 54 帧 | `devcoredump=0`，`dmesg` 固件报错 `0`，`cards=can` |
| **最终版本冒烟**：真实 NM `1.52.1` + 严格签名与单层变体校验 | `--check` 退出 `0`；无 `unavailable` / `malformed` 告警；`hold 6` 加入信道 6 并收到 6 帧；`0700` 目录、`cards`/`lock` 均为 `0600` | `devcoredump=0`，`dmesg` 固件报错 `0`，宿主链路保持 `5240 MHz / 160 MHz / 2401.9 Mbps` |

### 3.3 macOS 26.7.5 客户机部署验证

- `kmutil showloaded`：`ai.aneesiqbal.ReimsWlanAwdl (1.0.0)` 已加载。
- `ioreg`：`ReimsWlanDirect`（`IOProbeScore = 31000`，`graft-bound = Yes`，`IOMatchedAtBoot = Yes`）与子节点 `ReimsWlanAwdl`（`BSD Name = awdl0`，`AirLink`）均激活，**无** `ReimsWlanAwdlUnknownKernel`。
- `ifconfig awdl0`：`UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST`，`mtu 1484`，已分配链路本地 `fe80::` 地址。
- 屏幕共享（TCP `5900`）与 SSH（TCP `2222`）保持可用；`com.apple.sharingd` 的 `DiscoverableMode` 已设为 `Everyone`。

## 4. 护栏与回退

- **Wi-Fi 失联自愈看门狗（尽力而为）**：PVE 已启用 `um780-wifi-watchdog.timer` / `.service`（模板见 [um780-wifi-watchdog.sh](../scripts/helpers/um780-wifi-watchdog.sh)、[um780-wifi-watchdog.service](../configs/systemd/um780-wifi-watchdog.service) 与 [um780-wifi-watchdog.timer](../configs/systemd/um780-wifi-watchdog.timer)；支持按无线接口绑定探测并缓存网关、接口名与 Wi-Fi UUID，且 `nmcli --wait` 默认限定 15 秒；约 15 秒探测一次，持续失联约 30 秒后停止 `reims-vgpu-awdl-radio.{socket,service}`、清理 `rvg-awdl*` 并尝试重连，重连成功则直接结束，仍失联且持续约 60 秒才节流重载 `iwlmvm`；上述时间阈值均为尽力而为，不保证绝不中断连接；绝不删除 `cards` 或 `/sys/class/devcoredump/*`）。
- **备份与快照位置**：
  - VM 快照：`reims-ctl snapshot list mac` 中的 `pre-awdl-2675`（9 MB）。
  - 旧版 OpenCore：VM 目录下的 `opencore.old.qcow2` 与 `opencore.qcow2.bak-pre-awdl`。
  - 旧版宿主二进制、systemd 单元、初始 `cards` 与 QEMU 命令行：`<REIMS_HOME>/backups/pre-plan-c/`。
- **快速停用**：
  ~~~bash
  systemctl stop reims-vgpu-awdl-radio.socket reims-vgpu-awdl-radio.service
  ~~~
- **回退 VM 快照（先优雅关机）**：
  ~~~bash
  reims-ctl stop mac --timeout 0
  reims-ctl snapshot restore mac pre-awdl-2675
  ~~~

## 5. 测试边界与已知限制

- **端到端双向 AirDrop 尚未验收**：验证结束时客户机停留在 `loginwindow`，`sharingd` 会在登录 macOS 图形桌面后启动并按需激活 `awdl0`。请通过屏幕共享登录后将 iPhone / 另一台 Mac 设为「所有人」实测双向收发。
- **尚未实测的宿主场景**：
  - 宿主连接 **2.4 GHz** 上行时的 AX210 共存（本轮已测的是 5 GHz 信道 48 上行 + AWDL 信道 6）；
  - **自然漫游**（多 AP 环境切换）与 **NetworkManager 守护进程重启**；
  - 下次 PVE 重启后 `power_scheme=1` 生效状态下的复测。
- **NM 预拆表述边界**：本文记录的预拆行为是在主动 `nmcli con up` 重连序列中实机观测到的结果。
- **纯有线宿主约束**：当前 `iwlmvm` 共存准入要求存在由 NetworkManager 跟踪、状态为 `ACTIVATED`、具有有效 `ActiveAccessPoint` 且内核 `operstate` 为 `up` 的 station 接口；仅插网线且 Wi-Fi 空闲的宿主会保持 held 状态。
- **命令行环境变量**：在专用普通用户的桌面会话之外（如 `su - reims`）调用 `reims-ctl command mac` 或 `bluetooth-sharing` 时，需先执行 `export XDG_RUNTIME_DIR="/run/user/$(id -u)"`，以便 polkit 与 PipeWire 探测与实际 `labwc` 启动环境一致。
- **AirPlay 限制**：宿主机 Wi-Fi 未连接在信道 149 时，macOS 虚拟机不支持 AirPlay 接收。
- **上游补丁打包提醒**：提交或分发 `upstream/reims-vgpu` 改动时，务必一并纳入未跟踪文件 `crates/reims-vgpu-awdl-radio/src/manager.rs` 与 `manager/bus.rs`，并排除无关 `.sh` 文件的纯执行位变更。
