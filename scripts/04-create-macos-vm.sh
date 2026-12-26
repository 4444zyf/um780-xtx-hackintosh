#!/usr/bin/env bash
# 仅读取当前用户的 reims 注册表。窗口留给 tty1 中的 labwc 启动。
set -euo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
check_settings
check_account

MACOS_VERSION=${MACOS_VERSION:-tahoe}
VM_MEM=${VM_MEM:-6G}
VM_CPUS=${VM_CPUS:-6}
VM_RES=${VM_RES:-1920x1080}
VM_DISK_SIZE=${VM_DISK_SIZE:-128G}
VM_BORDERLESS=${VM_BORDERLESS:-false}
VM_GPU=${VM_GPU:-}
ctl="$REIMS_DIR/bin/reims-ctl"
[[ $VM_CPUS =~ ^[1-9][0-9]*$ ]] || die "VM_CPUS 须为正整数。"
[[ $VM_BORDERLESS == true || $VM_BORDERLESS == false ]] || die "VM_BORDERLESS 须为 true 或 false。"
as_reims test -x "$ctl" || die "未找到 reims-ctl，请先运行 02。"

# 同名 VM 或缺失的注册目录一律不重建；查询失败时也不继续。
vms=$(as_reims "$ctl" list --json)
if ! python3 -c '
import json, sys
rows = json.load(sys.stdin)
if any(row["name"] == sys.argv[1] for row in rows):
    sys.exit("同名 VM 已登记。请先检查 reims-ctl list 和 show；调参用 set。")
' "$VM_NAME" <<< "$vms"; then
    die "无法安全创建新 VM。未修改原有配置。"
fi

kernel=$(uname -r)
if [[ ! $kernel =~ ^([0-9]+)\.([0-9]+) ]] ||
    (( BASH_REMATCH[1] < 7 || (BASH_REMATCH[1] == 7 && BASH_REMATCH[2] < 2) )); then
    die "当前内核 $kernel 未满足 Linux ≥ 7.2，请先启动已安装的 PVE 7.3 内核。"
fi
for node in /dev/kvm /dev/udmabuf; do
    as_reims /bin/bash -c '[[ -r $1 && -w $1 ]]' _ "$node" ||
        die "$REIMS_USER 无法使用 $node，请检查模块与设备组权限。"
done

# gpus 即使没有设备也可能返回 0。按实际枚举序号选中 780M，避免误用 CPU 或另一块显卡。
# 两块同 ID 设备时不猜测，用户可按 gpus 的结果显式指定 VM_GPU。
if [[ -z $VM_GPU ]]; then
    devices=$(as_reims "$ctl" gpus)
    VM_GPU=$(awk '/^[[:space:]]*[0-9]+\. / && tolower($0) ~ /\[1002:15bf\]/ {
        sub(/\.$/, "", $1); print $1
    }' <<< "$devices")
    [[ $VM_GPU =~ ^[1-9][0-9]*$ ]] ||
        die "未唯一识别 1002:15bf，请用 reims-ctl gpus 核对驱动或指定 VM_GPU。"
fi

download_as_reims "$ctl" create "$VM_NAME" --macos "$MACOS_VERSION" \
    --memory "$VM_MEM" --cpus "$VM_CPUS" --resolution "$VM_RES" \
    --disk-size "$VM_DISK_SIZE" --graphics reims-vgpu --gpu "$VM_GPU" \
    --borderless "$VM_BORDERLESS"
as_reims "$ctl" show "$VM_NAME"
printf 'VM 已创建。请从 tty1 的 labwc 会话启动 reims-ctl start %s。\n' "$VM_NAME"
printf '在 macOS 完成安装并确认能从系统盘启动后，执行 reims-ctl eject %s。\n' "$VM_NAME"
