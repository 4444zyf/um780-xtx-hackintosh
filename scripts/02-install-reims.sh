#!/usr/bin/env bash
# 预编译包内含配套 QEMU。要修改源码，另在普通用户的 upstream/reims-vgpu
# 检出目录阅读 docs/install-from-source.md，然后审阅并运行 scripts/install-ctl.sh。
set -euo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
check_settings
check_account

# 审阅的周版 2026-12-22 缺少 screenshot 与全屏热键，默认跟随 nightly。
REIMS_CHANNEL=${REIMS_CHANNEL:-nightly}
case $REIMS_CHANNEL in stable|nightly) ;; *) die "REIMS_CHANNEL 只接受 stable 或 nightly。" ;; esac

# 固定安装器本身。get.sh 另以该发布版的 SHA256SUMS 校验实际下载的压缩包。
commit=89d1df9f1ef4971a260d01ffc487afbc0f3fe74c
digest=ce5db9f003976d80c3227553247ab46146cf1e83724fddeaa4cd16479da984ce
url="https://raw.githubusercontent.com/steelbrain/reims-vgpu/$commit/scripts/get.sh"
download_as_reims /bin/bash -s -- "$url" "$digest" "$REIMS_CHANNEL" <<'INSTALL'
set -euo pipefail
installer=$(mktemp "$HOME/.reims-get.XXXXXXXX")
trap 'rm -f -- "$installer"' EXIT
curl -q --fail --silent --show-error --location --retry 3 --connect-timeout 20 \
    --proto '=https' --proto-redir '=https' --output "$installer" "$1"
printf '%s  %s\n' "$2" "$installer" | sha256sum --check --status ||
    { echo '上游安装器摘要不符，已停止。' >&2; exit 1; }
sh "$installer" --dir "$REIMS_DIR" --channel "$3" </dev/null
INSTALL

# 登录 Shell 和交互式非登录 Bash 均可用。单独保存目录，改变 REIMS_DIR 后可重跑。
as_reims /bin/bash -s <<'PROFILE'
set -euo pipefail
[[ -x "$REIMS_DIR/bin/reims-ctl" ]] || { echo '安装目录缺少 reims-ctl。' >&2; exit 1; }
mkdir -p .config/um780-reims
file=.config/um780-reims/path.sh
{
    printf 'export REIMS_DIR="%s"\n' "$REIMS_DIR"
    cat <<'PATH_SETUP'
case "$PATH" in
    "$REIMS_DIR/bin"|"$REIMS_DIR/bin:"*) ;;
    *) export PATH="$REIMS_DIR/bin:$PATH" ;;
esac
PATH_SETUP
} > "$file"
# 由每次登录的 shell 解析 HOME。
# shellcheck disable=SC2016
hook='[ ! -r "$HOME/.config/um780-reims/path.sh" ] || . "$HOME/.config/um780-reims/path.sh"'
for rc in .bash_profile .bashrc; do
    if [[ -L $rc || ( -e $rc && ! -f $rc ) ]]; then
        echo "请先检查非常规文件 $rc" >&2
        exit 1
    fi
    if ! grep -Fqx -- "$hook" "$rc" 2>/dev/null; then
        if [[ -f $rc && ! -e $rc.pre-reims ]]; then
            cp -p -- "$rc" "$rc.pre-reims"
        elif [[ $rc == .bash_profile && ! -e $rc ]]; then
            # 新建 .bash_profile 时保留 Bash 原有的登录文件优先级。
            cat > "$rc" <<'LOGIN_FILES'
if [[ -r "$HOME/.bash_login" ]]; then
    . "$HOME/.bash_login"
elif [[ -r "$HOME/.profile" ]]; then
    . "$HOME/.profile"
fi
LOGIN_FILES
        fi
        printf '\n%s\n' "$hook" >> "$rc"
    fi
done
PROFILE

ctl="$REIMS_DIR/bin/reims-ctl"
as_reims "$ctl" --version
status=0
as_reims "$ctl" doctor </dev/null || status=$?
as_reims "$ctl" gpus
if ! as_reims "$ctl" screenshot --help >/dev/null 2>&1; then
    printf '此版本缺少 screenshot。需要截图和全屏热键时请检查版本或改用 nightly。\n' >&2
fi
if (( status != 0 )); then
    printf '已安装，doctor 返回 %s。请逐项核对 FAIL，参见 docs/troubleshooting.md。\n' "$status" >&2
    exit "$status"
fi
printf '安装和检查完成。请在 %s 的新 Bash 会话中使用 reims-ctl。\n' "$REIMS_USER"
