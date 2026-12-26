# `reims-vgpu` 源码补丁（Intel AX210 `iwlmvm` 共存 + macOS 26.7.5 AWDL）

<!-- SPDX-License-Identifier: GPL-2.0-or-later OR LGPL-3.0-or-later -->

## 许可说明

本目录下的补丁基于上游 [steelbrain/reims-vgpu](https://github.com/steelbrain/reims-vgpu)，仅用于修改和构建该上游项目，遵循与上游一致的双重许可：**`GPL-2.0-or-later OR LGPL-3.0-or-later`**。仓库其余脚本与文档采用根目录 [LICENSE](../LICENSE)（MIT）。

## 补丁信息

| 项目 | 说明 |
| --- | --- |
| 补丁文件 | [reims-vgpu-89d1df9-ax210-awdl-26.7.5.patch](reims-vgpu-89d1df9-ax210-awdl-26.7.5.patch) |
| 上游基准提交 | [`89d1df9f1ef4971a260d01ffc487afbc0f3fe74c`](https://github.com/steelbrain/reims-vgpu/tree/89d1df9f1ef4971a260d01ffc487afbc0f3fe74c) |
| 变更范围 | **15 个纯文本源文件**（含新增 `manager.rs` 与 `manager/bus.rs`），`+4050 / -105` 行 |
| 排除内容 | 不含二进制 `ReimsWlanAwdl.kext`、不含哈希清单（`set.toml`、`sources.toml`）、不含无关 `.sh` 权限变更 |
| 实测边界 | 已通过 PVE 实机 `ch 48 / 160 MHz`（`power_scheme=2`）压测及 macOS `26.7.5 (25G450)` `awdl0` 绑定；真实设备双向 AirDrop 等仍待验收，详见 [ax210-awdl-airdrop-coexistence.md](../docs/ax210-awdl-airdrop-coexistence.md) |

### 变更摘要

1. **纯 Rust NetworkManager D-Bus 预拆监听器**（`crates/reims-vgpu-awdl-radio/src/manager.rs`、`manager/bus.rs`）：零外部 D-Bus 依赖；在 `iwlmvm` 2.4/5 GHz 共存时直连 `/run/dbus/system_bus_socket`，在宿主状态切换或 `ActiveAccessPoint` 失效前锁存拆除并执行 5 秒稳定期保护；严格区分线上类型并禁止嵌套 `Variant` 解包，异常信号触发失败闭合重同步；日志不记录 SSID / BSSID / AP 对象路径。
2. **AX210 `iwlmvm` 准入与 MCC 跳频预算**（`shown.rs`、`host.rs`、`lib.rs`）：仅放行非 Wi-Fi 7 `iwlmvm` 2.4/5 GHz 共存（排除 `iwlmld`、`mt76`/`mt79`、6 GHz 与热点）；加入 15 秒最小驻留、15 秒间隔、60 秒最多 3 次切换、失败冷却 60 秒及 10 秒重建冷却。
3. **全路径延迟 `devcoredump` 监测与永久熔断**（`serve.rs`、`trial.rs`、`memory.rs`、`reims-vgpu-awdl-radio-try.rs`）：解耦首次 `--check` 能力报告与重建冷却；在试探（成功/取消/中止）、建链失败、普通离开及恢复探测启动失败等全路径保留操作前 dump 基线；保护 16 槽位永久排除记录不被覆盖或静默丢弃。
4. **静态最小权限账号与原子状态迁移**（`crates/reims-ctl/src/bluetooth_sharing.rs`、`tests.rs`）：以锁定系统账号 `reims-awdl` 替代会被经典 `dbus-daemon` 拒绝的 `DynamicUser=yes`，配置 `StateDirectoryMode=0700` 与 `UMask=0077`，并对旧软链接状态目录实施两阶段暂存与失败回滚。
5. **macOS 26.7.5 AWDL 内核白名单**（`guest/wlan/src/RwlnBuild.hpp`、`tests/build_test.cpp`）：补充 `xnu-12377.161.15.702.20~3` 与正向/负向（`~30`）构建测试。
6. **无线日志模板同步**（`crates/reims-ctl/src/logs/wireless/lines.txt`、`lines.rs`）。

## 应用补丁

在独立检出目录中执行（确保工作区干净）：

~~~bash
git clone https://github.com/steelbrain/reims-vgpu upstream/reims-vgpu
cd upstream/reims-vgpu
git checkout --detach 89d1df9f1ef4971a260d01ffc487afbc0f3fe74c
git apply --check ../../patches/reims-vgpu-89d1df9-ax210-awdl-26.7.5.patch
git apply ../../patches/reims-vgpu-89d1df9-ax210-awdl-26.7.5.patch
~~~

## 完整重新构建与部署

> **重要**：因为本补丁修改了 `guest/wlan/src/RwlnBuild.hpp`，刚打完补丁的干净检出在重新生成预编译集合前，`guest/tools/prebuilt.py check` 会报告头文件哈希过期；且 `reims-ctl` 在编译时会**内嵌** `guest/prebuilt/`。因此**不能只替换 `reims-vgpu-awdl-radio`**，必须先在 macOS 端重建预编译集合，再将其同步到 Linux 构建树并重新编译安装配套的 `reims-ctl` 与 `reims-vgpu-awdl-radio`。

### 1. macOS 端重建并校验预编译集合（x86-64 与 arm64e）

本机需安装完整 Xcode（`MacOSX26.2.sdk`）。显式传入 `DEVELOPER_DIR` 与 `SDKROOT`，避免命令行工具中的新版 SDK 触发 `tapi` 架构错误：

~~~bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export SDKROOT=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX26.2.sdk

make -C guest/wlan test-awdl
make -C guest prebuilt
make -C guest prebuilt-arm64e
make -C guest prebuilt-check
~~~

完成后，将新生成的 `guest/prebuilt/` 与 `guest/prebuilt-arm64e/` 完整同步（覆盖）到 PVE Linux 上同样已应用本补丁的 `upstream/reims-vgpu/` 检出目录中，并在 Linux 端再次执行校验：

~~~bash
python3 -I -B guest/tools/prebuilt.py check
python3 -I -B guest/tools/prebuilt.py check guest/prebuilt-arm64e
~~~

### 2. PVE Linux 端运行测试并构建配套 `reims-ctl` 与 `reims-vgpu-awdl-radio`

在 PVE 9（内核 `7.3.x-pve`）上使用上游 `rust-toolchain.toml` 指定的工具链先跑验证（**生产部署务必不要启用 `--features testkit`**）：

~~~bash
cargo clippy -p reims-vgpu-awdl -p reims-vgpu-awdl-radio --all-targets -- -D warnings
cargo test -p reims-vgpu-awdl -p reims-vgpu-awdl-radio
cargo test -p reims-vgpu-awdl-radio --features testkit
cargo test --manifest-path crates/reims-ctl/Cargo.toml -- \
  wlan_builds bluetooth_sharing airdrop logs::wireless::lines
~~~

部署前先按 [ax210-awdl-airdrop-coexistence.md](../docs/ax210-awdl-airdrop-coexistence.md#4-护栏与回退) 备份旧版 `reims-ctl`、`reims-vgpu-awdl-radio`（含 QEMU 同目录副本与 `/usr/local/libexec/` 副本）、systemd 单元、当前 `cards` 状态与 VM 快照，确认宿主已安装看门狗依赖（`iputils-ping`、`iproute2`、`network-manager`、`iw`、`systemd`、`kmod`），再部署 Wi-Fi 失联自愈看门狗模板（尽力而为，见 [um780-wifi-watchdog.sh](../scripts/helpers/um780-wifi-watchdog.sh)、[service](../configs/systemd/um780-wifi-watchdog.service)、[timer](../configs/systemd/um780-wifi-watchdog.timer)）及模块参数 [iwlwifi-awdl.conf](../configs/modprobe.d/iwlwifi-awdl.conf)。

#### 方式 A：完整源码构建安装（同时构建匹配的 QEMU、库、`reims-vgpu-awdl-radio` 与 `reims-ctl`）

在已同步 `guest/prebuilt*` 的检出目录中，以专用普通用户运行。注意：仓库脚本 `02-install-reims.sh` 写入的 `~/.config/um780-reims/path.sh` 会把 `$REIMS_DIR/bin` 放到 `PATH` 最前面，高于 Cargo 安装目录（`${CARGO_INSTALL_ROOT:-${CARGO_HOME:-$HOME/.cargo}}/bin`）。因此必须显式调用新装的 CLI，并调整 `PATH` 优先级，避免后续命令行或 `labwc/autostart` 继续调用未打补丁的归档版 `reims-ctl`：

~~~bash
./scripts/install-ctl.sh

CARGO_BIN="${CARGO_INSTALL_ROOT:-${CARGO_HOME:-$HOME/.cargo}}/bin"
# 将 $CARGO_BIN 放在 $REIMS_DIR/bin 之前写入 ~/.config/um780-reims/path.sh（或专用用户的登录 PATH）
export PATH="$CARGO_BIN:$PATH"
bash -lc 'command -v reims-ctl && reims-ctl --version'

export XDG_RUNTIME_DIR="/run/user/$(id -u)"
"$CARGO_BIN/reims-ctl" bluetooth-sharing install
"$CARGO_BIN/reims-ctl" set mac --wireless true
~~~

#### 方式 B：保留现有 QEMU，仅重编并安装匹配的 `reims-ctl` 与 `reims-vgpu-awdl-radio`

`crates/reims-ctl/Cargo.toml` 声明了独立工作区，需显式传入 `--target-dir "$PWD/target"`（否则产物默认位于 `crates/reims-ctl/target/release/reims-ctl`）：

~~~bash
cargo build --release --locked \
  -p reims-vgpu-awdl-radio --bin reims-vgpu-awdl-radio
cargo build --release --locked \
  --manifest-path crates/reims-ctl/Cargo.toml \
  --target-dir "$PWD/target" \
  --bin reims-ctl
~~~

将 `target/release/reims-vgpu-awdl-radio` 放入现有 QEMU 二进制同级目录（与 `reims-ctl bluetooth-sharing install` 查找路径一致），将配套 `target/release/reims-ctl` 替换进专用用户的 `$REIMS_DIR/bin/`（确保 `command -v reims-ctl` 指向已替换版本），然后以专用普通用户执行：

~~~bash
bash -lc 'command -v reims-ctl && reims-ctl --version'
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
reims-ctl bluetooth-sharing install
reims-ctl set mac --wireless true
~~~

`reims-ctl bluetooth-sharing install` 会同步安装 `/usr/local/libexec/reims-vgpu-awdl-radio` 与包含静态系统账号 `reims-awdl`、`StateDirectoryMode=0700`、`UMask=0077` 及 `KEEPS_OFF` 声明的 systemd 单元，并自动完成旧软链接状态目录的暂存迁移。

## 回退

按以下顺序执行，避免恢复后的旧 CLI 与新状态目录或旧 OpenCore 失配，也避免正在运行的看门狗 oneshot 在回退期间继续重连或重载模块：

1. **停止 VM 与看门狗（含正在运行的 oneshot 服务）**：
   ~~~bash
   reims-ctl stop mac --timeout 0
   sudo systemctl stop um780-wifi-watchdog.timer um780-wifi-watchdog.service
   # 如需重启后仍保持停用看门狗：
   sudo systemctl disable --now um780-wifi-watchdog.timer
   ~~~
2. **停止无线共享服务**：
   ~~~bash
   sudo systemctl stop reims-vgpu-awdl-radio.socket reims-vgpu-awdl-radio.service
   ~~~
3. **保留当前崩溃熔断记录**：先备份当前 `/var/lib/reims-vgpu-awdl-radio/cards`（或对应旧路径下的 `cards`），**不要删除**永久熔断记录。
4. **恢复匹配的旧版程序、单元与状态目录布局**：
   - 将备份的未打补丁 `reims-ctl` 与 `reims-vgpu-awdl-radio`（QEMU 同级目录副本与 `/usr/local/libexec/reims-vgpu-awdl-radio` 两处）及旧 systemd 单元拷回原位。
   - 恢复与旧单元匹配的状态目录布局（例如旧版 `DynamicUser=yes` 单元预期数据位于 `/var/lib/private/reims-vgpu-awdl-radio/` 且存在软链接 `/var/lib/reims-vgpu-awdl-radio -> private/reims-vgpu-awdl-radio`），并将第 3 步保留的 `cards` 放回对应目录。
   - 执行 `sudo systemctl daemon-reload`（若需恢复旧无线服务再重新启用 socket）。
5. **恢复 VM 镜像并核验下次启动**：恢复旧 `opencore.old.qcow2`（或 `reims-ctl snapshot restore mac <快照名>`），启动 VM 后确认旧版 `reims-ctl` 不会把已打补丁的 `ReimsWlanAwdl.kext` 重新注入 OpenCore。
6. **（可选）回滚源码补丁**：在 `upstream/reims-vgpu` 内执行 `git apply -R ../../patches/reims-vgpu-89d1df9-ax210-awdl-26.7.5.patch`。

[返回仓库首页](../README.md) · [AX210 共存方案与实测报告](../docs/ax210-awdl-airdrop-coexistence.md)
