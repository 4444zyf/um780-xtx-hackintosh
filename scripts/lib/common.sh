#!/usr/bin/env bash
# 供 01–04 引用。只信任管理员指定的参数，不以 root 读取用户的启动脚本。
REIMS_USER=${REIMS_USER:-reims}
REIMS_HOME=${REIMS_HOME:-/mnt/pve/wd/reims}
REIMS_DIR=${REIMS_DIR:-"$REIMS_HOME/reims-ctl"}
VM_NAME=${VM_NAME:-mac}
SOCKS5_PROXY=${SOCKS5_PROXY:-}
LIB_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)

die() { printf '错误：%s\n' "$*" >&2; exit 1; }

require_root() {
    (( EUID == 0 )) || die "此步骤需要在目标 PVE 主机上以 root 运行。"
}

# 路径会同时出现在 passwd、登录脚本、PATH 与 systemd 指令中。
check_path() {
    local LC_ALL=C
    [[ $1 =~ ^/[A-Za-z0-9_+./-]+$ && $1 != */ && $1 != *//* &&
       $1/ != */../* && $1/ != */./* ]] || die "请使用不含空格、. 或 .. 路径段的绝对路径。"
}

check_settings() {
    local LC_ALL=C
    [[ $REIMS_USER =~ ^[a-z_][a-z0-9_-]{0,31}$ && $REIMS_USER != root ]] ||
        die "REIMS_USER 须为专用的非 root Linux 用户名。"
    check_path "$REIMS_HOME"
    check_path "$REIMS_DIR"
    [[ $REIMS_HOME != /root && $REIMS_HOME != /root/* && $REIMS_DIR != "$REIMS_HOME" ]] ||
        die "请使用独立的非 root 家目录和程序子目录。"
    [[ $VM_NAME =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}$ ]] ||
        die "VM_NAME 应为 1–64 位 ASCII 字母、数字或 _.-，不能以点或连字符开头。"
}

check_pve() {
    [[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] || die "只支持 x86_64 Linux。"
    [[ -r /etc/os-release ]] || die "找不到 /etc/os-release。"
    # shellcheck source=/dev/null
    . /etc/os-release
    [[ ${ID:-} == debian && ${VERSION_ID:-} == 13 ]] || die "需要 Debian 13 (trixie)。"
    command -v pveversion >/dev/null && [[ $(pveversion) == pve-manager/9.* ]] ||
        die "需要 Proxmox VE 9。"
}

check_storage() {
    local storage
    if [[ $REIMS_HOME =~ ^(/mnt/pve/[^/]+)(/|$) ]]; then
        storage=${BASH_REMATCH[1]}
        [[ $REIMS_HOME != "$storage" ]] || die "请将家目录设为存储下的独立子目录。"
        mountpoint -q -- "$storage" || die "$storage 未挂载，停止以免写入系统盘。"
    fi
}

check_account() {
    local record uid home shell
    check_storage
    record=$(getent passwd "$REIMS_USER") || die "请先执行 01 创建用户。"
    IFS=: read -r _ _ uid _ _ home shell <<< "$record"
    [[ $uid =~ ^[1-9][0-9]*$ && $home == "$REIMS_HOME" ]] ||
        die "账号 UID 或家目录不匹配，请检查 REIMS_USER 和 REIMS_HOME。"
    [[ $shell == /bin/bash || $shell == /usr/bin/bash ]] || die "该用户的登录 shell 必须为 Bash。"
    [[ -d $home && ! -L $home && $(stat -c %u -- "$home") == "$uid" ]] ||
        die "家目录不存在、为符号链接或所有者不符。请先核对挂载与权限。"
    (( EUID == 0 || EUID == uid )) || die "请以 root 或 $REIMS_USER 运行。"
}

# 即使仓库在只有管理员可读的目录，也由普通用户执行下载和家目录写入。
# 隔离 root 的 HOME、代理、图形会话、XDG 配置和用户总线。
as_reims() {
    local uid runtime
    uid=$(id -u "$REIMS_USER") || die "无法查询用户。"
    [[ $uid =~ ^[1-9][0-9]*$ ]] || die "拒绝以 root 运行 reims。"
    runtime=/run/user/$uid
    # HOME 和位置参数必须等到切换用户后才展开。
    # shellcheck disable=SC2016
    local -a cmd=(env -i "HOME=$REIMS_HOME" "USER=$REIMS_USER" "LOGNAME=$REIMS_USER"
        "REIMS_DIR=$REIMS_DIR" "VM_NAME=$VM_NAME" "SHELL=/bin/bash" "LANG=C.UTF-8"
        "PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" "XDG_RUNTIME_DIR=$runtime"
        "DBUS_SESSION_BUS_ADDRESS=unix:path=$runtime/bus" /bin/bash -c
        'set -eu; umask 077; cd -- "$HOME"; exec "$@"' reims-user "$@")
    if (( EUID == 0 )); then
        runuser -u "$REIMS_USER" -- "${cmd[@]}"
    else
        (( EUID == uid )) || die "当前用户与 REIMS_USER 不符。"
        "${cmd[@]}"
    fi
}

download_as_reims() {
    if [[ -z $SOCKS5_PROXY ]]; then
        as_reims "$@"
    else
        as_reims env "SOCKS5_PROXY=$SOCKS5_PROXY" "PROXY_LOOPBACK=${PROXY_LOOPBACK:-127.0.0.1}" /bin/bash -c \
            "$(cat "$LIB_DIR/with-proxy.sh")" reims-download "$@"
    fi
}
