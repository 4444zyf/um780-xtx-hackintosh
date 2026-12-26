# UM780 XTX 硬件档案

本表记录目标配置的型号与设备 ID，供核对不同批次的机器。网卡、无线模块和固件可能随出货批次变化。没有列出设备地址、磁盘身份、主机名或内网信息。

| 部件 | 参考型号和 ID | 在本方案中的用途 |
| --- | --- | --- |
| APU | AMD Ryzen 7 7840HS，8 核 16 线程 | 启用 SVM，Linux 通过 KVM 运行 x86-64 客户机。初始分配 6 个 vCPU。 |
| 集成显卡 | AMD Radeon 780M，`1002:15bf`，rev c2，DCN 3.1.4 | 宿主使用 amdgpu + Mesa RADV，显示器接主机 DP / HDMI。不要将核显绑定至 vfio-pci。 |
| HDMI / DP 音频 | AMD `1002:1640` | 显示器或接收机需要支持音频，并在 PipeWire 中选中对应输出。 |
| 模拟音频 | AMD HD Audio 控制器 `1022:15e3`，Realtek ALC256 编解码器 | PCI ID 标识控制器。ALC256 型号另从 ALSA codec 信息核对。 |
| 有线网络 | 双 Realtek RTL8125，`10ec:8125`，各 2.5 GbE | 保留管理桥与原有 VM 的网络。两个网口均在使用时跳过网线直连助手。 |
| 无线和蓝牙 | Intel AX210 `8086:2725`，USB 蓝牙 `8087:0032` | 默认留给 Linux（macOS 可走 QEMU 用户态 NAT）。如需启用原生 Wi-Fi / 蓝牙 / AWDL 实验性共存，见 [AX210 共存方案](ax210-awdl-airdrop-coexistence.md)。 |
| USB4 | 两个 AMD Pink Sardine USB4 控制器，`1022:1668` / `1022:1669` | 保留在宿主。首次测试优先直连 DP 或 HDMI，减少扩展坞和转接链路。 |
| 存储与扩展 | 两个 M.2 2280 NVMe 槽，OCuLink 转接板占用其中一个 | 外接 RX 6600 前先核对系统盘、VM 数据盘和备份位置，避免拆下正在使用的盘。 |

[机型拆解与接口参考](https://www.notebookcheck.net/Minisforum-EliteMini-UM780-XTX-review-The-mini-PC-with-an-AMD-Ryzen-7-7840HS-and-a-Radeon-780M-has-been-given-OCuLink-and-USB-4-connections.775606.0.html) · [M.2 与 OCuLink 转接板安装示例](https://winandinet.jp/entry/minisforum-um780-xtx-review/)

## 本机核对

~~~bash
lscpu | grep -Ei 'model name|virtualization'
lspci -nnk | grep -Ei -A3 'VGA|Display|Audio|Ethernet|Network|USB4|Thunderbolt'
lsusb -d 8087:0032
grep -h '^Codec:' /proc/asound/card*/codec* 2>/dev/null
free -h
df -h "$HOME"
~~~

在专用用户的终端执行后两项，确认家目录位于预期存储。只公开必要的型号、设备 ID、驱动版本及错误摘要。发布前手工检查输出，尤其是挂载路径和 USB 设备描述。

## 内存预算

780M 使用系统内存。先扣除固件预留的 UMA、PVE 与存储缓存、已有 VM 的峰值用量，再决定 macOS 的内存。下表是调试起点，不能替代实测。

| 物理内存 | macOS 建议起点 | 运行建议 |
| --- | --- | --- |
| 16 GB | 6 GiB、6 vCPU、单屏 1920×1080 | 名义上余约 10 GiB，仍需扣除 UMA 和虚拟化开销。保留 iStoreOS 余量，避免安装期间并发大任务。 |
| 32 GB | 先用 8 GiB，稳定后按负载尝试 10–12 GiB | 更适合开发工具、多应用及较高分辨率。为宿主、ZFS ARC 和其他 VM 留出峰值余量。 |

观察 `free -h` 的 available、`vmstat 1` 的 si/so 和宿主日志中的 OOM。若出现持续换页或路由 VM 延迟升高，优先降低分辨率和并发负载。客户机关机后再用 `reims-ctl set mac --memory 6G --cpus 6` 调整。调整内存不会增加存储容量，另需预留 macOS 安装、更新、磁盘增长及备份所需的空间。

[返回部署说明](../README.md) · [排障](troubleshooting.md)
