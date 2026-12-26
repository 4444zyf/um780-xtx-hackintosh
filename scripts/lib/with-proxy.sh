#!/usr/bin/env bash
# 由 common.sh 在普通用户进程中调用。ureq 的默认构建支持 HTTP CONNECT，
# 未启用 socks-proxy，因此给 curl、reims-ctl 与 reims-util 提供同一临时入口。
set -euo pipefail
umask 077
(( EUID != 0 && $# > 0 )) || { echo '需要普通用户和下载命令。' >&2; exit 1; }
if [[ ! ${SOCKS5_PROXY:-} =~ ^socks5h?://([A-Za-z0-9_.-]+):([1-9][0-9]{0,4})$ ]] ||
    (( BASH_REMATCH[2] > 65535 )); then
    echo 'SOCKS5_PROXY 应为无凭据的 socks5h://主机:端口。' >&2
    exit 1
fi
upstream="${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"
command -v tinyproxy >/dev/null || { echo '请先安装 tinyproxy-bin。' >&2; exit 1; }

loopback=${PROXY_LOOPBACK:-127.0.0.1}
port=$(python3 - "$loopback" <<'PY'
import ipaddress, socket, sys
address = ipaddress.IPv4Address(sys.argv[1])
if not address.is_loopback:
    sys.exit("仅允许 IPv4 回环地址")
with socket.socket() as sock:
    sock.bind((str(address), 0))
    print(sock.getsockname()[1])
PY
)
tmp=$(mktemp -d "${XDG_RUNTIME_DIR:-$HOME}/reims-proxy.XXXXXXXX")
proxy_pid=
cleanup() {
    if [[ -n $proxy_pid ]]; then
        kill "$proxy_pid" 2>/dev/null || true
        wait "$proxy_pid" 2>/dev/null || true
    fi
    rm -f -- "$tmp/proxy.conf" "$tmp/proxy.pid" "$tmp/proxy.log"
    rmdir -- "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
cat > "$tmp/proxy.conf" <<CONF
Listen $loopback
Port $port
Allow ${loopback%%.*}.0.0.0/8
Upstream socks5 $upstream
PidFile "$tmp/proxy.pid"
Timeout 300
LogLevel Error
DisableViaHeader Yes
ConnectPort 443
ConnectPort 80
CONF
tinyproxy -d -c "$tmp/proxy.conf" </dev/null >"$tmp/proxy.log" 2>&1 &
proxy_pid=$!
# 只使用本次子进程确实监听的端口。绑定失败时停止，不回退为直连。
ready=0
for _ in {1..50}; do
    kill -0 "$proxy_pid" 2>/dev/null || break
    if ss -H -ltnp "sport = :$port" | grep -F "pid=$proxy_pid," >/dev/null; then
        ready=1
        break
    fi
    sleep 0.1
done
(( ready )) || { echo '本机临时代理启动失败，请检查 tinyproxy-bin 和用户运行目录。' >&2; exit 1; }
url="http://$loopback:$port"
export ALL_PROXY="$url" HTTPS_PROXY="$url" HTTP_PROXY="$url"
export all_proxy="$url" https_proxy="$url" http_proxy="$url"
unset SOCKS5_PROXY
"$@"
