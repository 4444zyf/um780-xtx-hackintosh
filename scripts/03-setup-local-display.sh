#!/usr/bin/env bash
# 不重启任何 getty。--disable 只撤销本步骤，保留 02 的 PATH 与所有 VM。
set -euo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
require_root
check_settings
check_pve
mode=${1:---install}
[[ $# -le 1 && ( $mode == --install || $mode == --disable ) ]] ||
    die "用法：$0 [--install|--disable]"
VM_AUTOSTART=${VM_AUTOSTART:-1}
[[ $VM_AUTOSTART == 0 || $VM_AUTOSTART == 1 ]] || die "VM_AUTOSTART 只能为 0 或 1。"

configs="$SCRIPT_DIR/../configs"
dropin=getty@tty1.service.d/autologin.conf
SYSTEMD_DIR=${SYSTEMD_DIR:-/etc/systemd/system}
check_path "$SYSTEMD_DIR"
dest="$SYSTEMD_DIR/$dropin"
render_getty() {
    sed -e "s|@REIMS_USER@|$REIMS_USER|g" -e "s|@REIMS_HOME@|$REIMS_HOME|g" \
        "$configs/systemd/$dropin"
}
if [[ -e $dest || -L $dest ]]; then
    if [[ ! -f $dest || -L $dest ]] || ! render_getty | cmp -s - "$dest"; then
        die "$dest 已有其他内容，拒绝覆盖或删除。请先核对账号和现有配置。"
    fi
fi
if [[ $mode == --disable ]]; then
    # 即使用户存储掉线，也先关闭匹配的自动登录。
    rm -f -- "$dest"
    systemctl daemon-reload
fi
check_account
if [[ $mode == --install ]]; then
    as_reims test -x "$REIMS_DIR/bin/reims-ctl" || die "请先运行 02。"
    if ! command -v labwc >/dev/null || ! command -v foot >/dev/null; then
        die "缺少 labwc 或 foot，请先运行 01。"
    fi
fi

# 只将模板内容传给普通用户，绝不以 root 写入或 source 该用户的文件。
autostart=$(cat "$configs/labwc/autostart")
rc=$(cat "$configs/labwc/rc.xml")
as_reims /bin/bash -s -- "$mode" "$VM_AUTOSTART" "$autostart" "$rc" <<'SESSION'
set -euo pipefail
saved=.config/um780-reims/display
files=(.bash_profile .config/labwc/autostart .config/labwc/rc.xml)
mkdir -p "$saved" .config/labwc

# 保存首次部署前的内容。遇到部署后手工修改过的文件时，保留现场。
for file in "${files[@]}"; do
    copy=$saved/${file##*/}
    if [[ -L $file || ( -e $file && ! -f $file ) ]]; then
        echo "请先检查非常规文件 $file" >&2
        exit 1
    fi
    if [[ -f $copy.last ]] && ! cmp -s -- "$copy.last" "$file"; then
        echo "$file 已手动修改。请合并或备份后对照 $copy.last 处理。" >&2
        exit 1
    fi
done

if [[ $1 == --disable ]]; then
    for file in "${files[@]}"; do
        copy=$saved/${file##*/}
        [[ -f $copy.last ]] || continue
        if [[ -f $copy.before ]]; then
            mv -- "$copy.before" "$file"
        else
            rm -f -- "$file"
        fi
        rm -f -- "$copy.last"
    done
    exit 0
fi

for file in "${files[@]}"; do
    copy=$saved/${file##*/}
    if [[ ! -f $copy.last && ! -f $copy.before && -f $file ]]; then
        cp -p -- "$file" "$copy.before"
    fi
done

{
    if [[ -f $saved/.bash_profile.before ]]; then cat "$saved/.bash_profile.before"; fi
    printf '\n# UM780 XTX · 仅本机 tty1 登录时进入 Wayland\n'
    cat <<'LOGIN'
if [[ $- == *i* && -t 0 && -z ${SSH_CONNECTION:-} && -z ${SSH_TTY:-} &&
      -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} && $(tty) == /dev/tty1 ]]; then
LOGIN
    printf '    export VM_NAME=%q VM_AUTOSTART=%q\n' "$VM_NAME" "$2"
    cat <<'LOGIN'
    (
        export XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=labwc
        if [[ -n ${XDG_RUNTIME_DIR:-} && -S $XDG_RUNTIME_DIR/bus ]]; then
            export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
            labwc
        else
            dbus-run-session -- labwc
        fi
    )
    # 返回 shell，避免 labwc 退出或失败时 getty 反复自动登录。
fi
LOGIN
} > "$saved/.bash_profile.next"
bash -n "$saved/.bash_profile.next"
printf '%s\n' "$3" > "$saved/autostart.next"
printf '%s\n' "$4" > "$saved/rc.xml.next"
sh -n "$saved/autostart.next"
chmod 0700 "$saved/autostart.next"
for file in "${files[@]}"; do
    copy=$saved/${file##*/}
    cp -p -- "$copy.next" "$file"
    mv -- "$copy.next" "$copy.last"
done
SESSION

if [[ $mode == --install ]]; then
    mkdir -p -- "$(dirname -- "$dest")"
    tmp=$(mktemp "$dest.XXXXXXXX")
    trap 'rm -f -- "$tmp"' EXIT
    render_getty > "$tmp"
    chmod 0644 "$tmp"
    mv -fT -- "$tmp" "$dest"
    systemctl daemon-reload
    printf '已配置 %s 的 tty1 自动登录。请完成 04 后再切换本机会话。\n' "$REIMS_USER"
else
    printf '已撤销本步骤。现有会话仍在运行，下一次登录生效。\n'
fi
