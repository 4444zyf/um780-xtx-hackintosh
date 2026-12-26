#!/usr/bin/env bash
# 仅安装软件并配置专用账号。仓库、内核启动项和主机重启由管理员决定。
set -euo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

require_root
check_settings
check_pve
check_storage

if getent passwd "$REIMS_USER" >/dev/null; then
    check_account
elif [[ -e $REIMS_HOME || -L $REIMS_HOME ]]; then
    die "新账号的家目录已经存在。请核对数据，勿将已有目录交给新用户。"
elif [[ ! -d $(dirname -- "$REIMS_HOME") ]]; then
    die "家目录的父目录不存在。请确认存储已挂载并准备好父目录。"
fi

packages=(
    proxmox-kernel-7.3 libfdt1 libslirp0 libspice-server1
    mesa-vulkan-drivers mesa-va-drivers vulkan-tools vainfo libvulkan1
    libgl1-mesa-dri libegl-mesa0 libgbm1 libepoxy0 libgtk-3-0t64 libusb-1.0-0
    labwc foot wayland-utils xwayland libxkbcommon-x11-0 libx11-xcb1 fonts-wqy-microhei
    dbus-user-session libpam-systemd pipewire pipewire-pulse wireplumber
    alsa-utils pulseaudio-utils curl ca-certificates pciutils usbutils
    python3 tinyproxy-bin iproute2 kmod
)

apt-get update
if ! LC_ALL=C apt-cache policy proxmox-kernel-7.3 | grep -E 'Candidate: [0-9]' >/dev/null; then
    die "未找到 proxmox-kernel-7.3 候选版本，先检查 PVE 9 的 opt-in 仓库。"
fi
# --no-remove 避免包冲突时卸载 PVE 组件。tinyproxy-bin 只提供命令，不装系统代理服务。
apt-get --no-remove --no-install-recommends -y install "${packages[@]}"

for group in kvm render video input audio; do
    getent group "$group" >/dev/null || groupadd --system "$group"
done
if ! getent passwd "$REIMS_USER" >/dev/null; then
    useradd --create-home --home-dir "$REIMS_HOME" --shell /bin/bash --user-group "$REIMS_USER"
fi
check_account
usermod --append --groups kvm,render,video,input,audio "$REIMS_USER"
loginctl enable-linger "$REIMS_USER"
id "$REIMS_USER"
printf '当前仍运行 %s。请在维护窗口重启并确认 uname -r 为 7.3.x-pve，再执行 02。\n' "$(uname -r)"
printf '重启前请安排好 iStoreOS 等现有 VM 和备用管理通道，保留旧内核以便回退。\n'
