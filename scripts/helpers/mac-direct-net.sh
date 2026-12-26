#!/usr/bin/env bash
# 临时调试工具，仅用于接到 Mac「互联网共享」的空闲网口。主部署流程从不调用。
# 用 DIRECT_IFACE 指定独立接口。默认只添加本地地址，绝不替换已有默认路由。
set -euo pipefail
umask 077
action=${1:-status}
iface=${DIRECT_IFACE:-}
[[ $iface =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,14}$ && $iface != lo ]] ||
    { echo '请用 DIRECT_IFACE 指定独立、未入桥的有线接口。' >&2; exit 1; }
case $action in
    status) ip -br -4 addr show dev "$iface"; ip -4 route show dev "$iface"; exit ;;
    up|down) ;;
    *) echo "用法：$0 {status|up|down}" >&2; exit 2 ;;
esac
(( EUID == 0 )) || { echo '临时变更接口需要 root。' >&2; exit 1; }

export DIRECT_ADDRESS=${DIRECT_ADDRESS:-192.0.2.4/24}
export DIRECT_GATEWAY=${DIRECT_GATEWAY:-192.0.2.1}
# 以上为 RFC 5737 示例占位地址，实际使用时请改为 Mac「互联网共享」网段中的地址与网关。
export DIRECT_PROXY_IP=${DIRECT_PROXY_IP:-}
export DIRECT_DEFAULT=${DIRECT_DEFAULT:-0}
export DIRECT_METRIC=${DIRECT_METRIC:-42000}
state_dir=${DIRECT_STATE_DIR:-/run/mac-direct-net}
mkdir -p -- "$state_dir"
exec 9>"$state_dir/lock"
flock -n 9 || { echo '已有直连操作正在运行。' >&2; exit 1; }

# ip -j 返回结构化数据。用标准库核验网段和接口，保存精确的逆操作，不使用 eval。
exec python3 - "$action" "$iface" "$state_dir/$iface.json" <<'PY'
import ipaddress as net
import json
import os
from pathlib import Path
import subprocess
import sys

action, dev, path = sys.argv[1:]
state = Path(path)


def inspect(*args):
    return json.loads(subprocess.check_output(["ip", "-j", *args]))


def change(*args):
    subprocess.run(["ip", *args], check=True)


def link():
    info, = inspect("-d", "link", "show", "dev", dev)
    if info.get("master") or info.get("linkinfo", {}).get("info_kind") or info.get("link_type") != "ether":
        sys.exit("拒绝操作桥、桥成员、虚拟设备或非以太网接口。")
    return info


def addresses():
    return inspect("addr", "show", "dev", dev)[0].get("addr_info", [])


def occupied():
    return any(a["family"] == "inet" or a["scope"] != "link" for a in addresses())


def restore(record):
    if link()["ifindex"] != record["index"]:
        sys.exit("接口已更换，已保留状态文件。请手工核对。")
    for route in reversed(record["routes"]):
        change("-4", "route", "del", *route)
        record["routes"].pop()
        save(record)
    if record["address"]:
        change("-4", "addr", "del", record["address"], "dev", dev)
        record["address"] = None
        save(record)
    if record["raised"]:
        if occupied():
            sys.exit("接口已有其他地址，保留 UP 状态。请核对后再执行 down。")
        change("link", "set", "dev", dev, "down")
    state.unlink()


def save(record):
    tmp = state.with_suffix(".tmp")
    tmp.write_text(json.dumps(record))
    tmp.replace(state)


if action == "down":
    if state.exists():
        restore(json.loads(state.read_text()))
    sys.exit(0)
if state.exists():
    sys.exit("已有直连状态。请先检查 status，需要重新配置时先执行 down。")

info = link()
if occupied():
    sys.exit("接口已有地址，请使用未配置的专用网口。")
addr = net.IPv4Interface(os.environ["DIRECT_ADDRESS"])
gateway = net.IPv4Address(os.environ["DIRECT_GATEWAY"])
proxy = os.environ["DIRECT_PROXY_IP"]
default = os.environ["DIRECT_DEFAULT"]
metric = int(os.environ["DIRECT_METRIC"])
if default not in ("0", "1") or not 0 < metric < 2**32:
    sys.exit("DIRECT_DEFAULT 只接受 0 或 1，DIRECT_METRIC 须为正的 32 位整数。")
reserved = {addr.network.network_address, addr.network.broadcast_address}
if gateway not in addr.network or gateway == addr.ip or {gateway, addr.ip} & reserved:
    sys.exit("直连 IPv4 地址和网关必须是同一子网内两个不同的可用地址。")
routes = inspect("-4", "route", "show", "table", "all")
targets = []
if proxy:
    host = net.IPv4Address(proxy)
    if host not in addr.network:
        targets.append(f"{host}/32")
for route in routes:
    dst = route.get("dst", "default")
    if dst in ("default", "0.0.0.0/0"):
        if default == "1":
            sys.exit("主机已有默认路由，拒绝更改。可仅指定 DIRECT_PROXY_IP。")
        continue
    subnet = net.IPv4Network(dst, strict=False)
    if subnet.overlaps(addr.network) or any(subnet.overlaps(net.IPv4Network(t)) for t in targets):
        sys.exit("直连网段或代理路由与现有路由冲突，停止操作。")
if default == "1":
    targets.append("default")

record = {"index": info["ifindex"], "raised": False, "address": None, "routes": []}
save(record)
try:
    if "UP" not in info["flags"]:
        change("link", "set", "dev", dev, "up")
        record["raised"] = True
        save(record)
    change("-4", "addr", "add", str(addr), "dev", dev)
    record["address"] = str(addr)
    save(record)
    for target in targets:
        route = [target, "via", str(gateway), "dev", dev, "metric", str(metric)]
        change("-4", "route", "add", *route)
        record["routes"].append(route)
        save(record)
except (Exception, KeyboardInterrupt):
    restore(record)
    raise
print("临时直连已配置。请在调试结束后执行 down。")
PY
