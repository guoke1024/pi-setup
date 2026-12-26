# Pi Setup — 树莓派断电触发热点配网

给目前仍靠网线直连电脑的树莓派加一个“手机/电脑连热点→填 WiFi→树莓派自动连上”的配网功能。
不重烧系统、不碰原有 WiFi 配置，只新增一个开机计数器 + 按需启动的热点/网页。

## 工作原理

1. 每次开机最早阶段（`sysinit` 之前）把 `/var/lib/pi-setup/count` 加 1（实测上电约 7 秒完成写入）。
2. 计数 ≥ 3 时（两次快速上电断电后的第三次开机）立即启动热点和配网页面。
3. 否则按正常开机处理：等待 60 秒看有没有连上 WiFi 或以太网。一直没连上（原来的热点关了、换了网络等）→ 自动打开配网热点，无需任何操作。
4. 连上了网络 → 再等 30 秒（约上电 42 秒）把计数清 0，方便快速重试。
5. 热点和配网页面的细节：
   - NetworkManager 的 AP 模式：热点 `PiSetup-<wlan0 MAC 后4位>`（开放网络，2.4GHz 信道 6），IP `192.168.4.1/24`。
   - `dnsmasq` 共享模式提供 DHCP/DNS，`dnsmasq-shared.d` 把所有域名指向 `192.168.4.1` 并下发 DHCP option 114 → 手机/电脑会自动弹出配网门户。
   - Python 门户：`/api/connect` 收到 WiFi 名称/密码后 → 关热点 → `nmcli` 新建连接并连接（最多等 45 秒）→ 成功则计数清零并重启，树莓派自动连新 WiFi；失败则删掉失败的连接配置、热点重启，页面显示错误。
6. 成功连上后重启进入正常模式，热点服务不会再启用。

## 安装（在电脑上执行，走现有网线 SSH）

在项目根目录执行（把 `<用户名>`、`<树莓派IP>` 换成你自己的）：

```powershell
scp -r .\pi-provision <用户名>@<树莓派IP>:/tmp/
ssh -t <用户名>@<树莓派IP> "sudo bash /tmp/pi-provision/install.sh"
```

也可以先在项目根目录 `tar -czf pi-provision.tar.gz pi-provision` 打成压缩包再传（见根 README）。

脚本会把程序装到 `/opt/pi-setup`，配置在 `/etc/pi-setup`，计数在 `/var/lib/pi-setup`，
并启用 `pi-setup-early.service`、`pi-setup-boot.service` 两个开机服务。安装结束时屏幕会打印热点名（形如 `PiSetup-XXXX`，后四位取自 wlan0 MAC）。

> 安装过程会短暂执行 `systemctl stop pi-setup-ap/portal`，但这两个服务此时并未运行；网线 SSH 不受影响。

## 自动配网热点（无需操作）

树莓派开机后 60 秒内如果既没连上 WiFi 也没连上以太网（换了环境、原来的热点关了），会自动打开 `PiSetup-XXXX` 热点和配网页面，直接连上填 WiFi 即可。

## 手动触发热点（已连网时重新配网，按顺序）

前提：树莓派上一次开机已正常运行超过约 42 秒（计数为 0）。

1. 断开树莓派电源。
2. 第一次上电，**等绿色指示灯开始闪烁后**再数约 **10 秒**拔电（从上电一瞬间就算时间会太早，系统还没跑到计数那一步）。
3. 第二次上电，同样等绿灯开始闪烁后数约 **10 秒**再拔电。两次都要拔，中间别让它跑到 42 秒。
4. 第三次上电，等约 **15–20 秒**，用手机/电脑搜索 WiFi：`PiSetup-XXXX`（安装时打印的四个字符）。

如果没看到热点：说明这次没触发——拔电太早（上电不到 8 秒，计数还没写）或太晚（上电超过约 42 秒，计数已清 0）。等树莓派正常开机约 42 秒（计数归零）后重试。

### SSH 手动触发（树莓派连得上 SSH 时）

```bash
sudo systemctl start pi-setup-ap.service pi-setup-portal.service
# 配网完成后关闭：
sudo systemctl stop pi-setup-portal.service pi-setup-ap.service
```

## 用手机/电脑配网

1. 连上开放热点 `PiSetup-XXXX`。大多数手机会自动弹出“登录/配置”页面；没有自动弹出时，浏览器打开 **http://192.168.4.1/**。
2. 输入要连的 WiFi 名称和密码（无密码可留空；隐藏网络勾选对应选项），点“连接并保存”。
3. 此时热点会短暂消失（正常）。成功的话页面先显示成功提示，随后树莓派重启并自动连上新 WiFi；失败的话热点会回来，页面显示失败原因，可修改后重试。

## 常用检查命令（SSH 上执行）

```bash
cat /var/lib/pi-setup/count                 # 当前开机计数
journalctl -u pi-setup-early.service -b --no-pager | tail -10
journalctl -u pi-setup-boot.service -b --no-pager | tail -20
systemctl status pi-setup-ap.service pi-setup-portal.service
journalctl -u pi-setup-portal.service -b --no-pager | tail -50
cat /run/pi-setup/state.json 2>/dev/null    # 门户当前状态（调试用）
```

## 卸载

```bash
sudo bash /tmp/pi-provision/uninstall.sh
```

卸载会删除所有 pi-setup 文件/服务/热点配置，恢复安装前的行为；不会动原来的 WiFi 配置。

## 已知限制

- 只支持 WPA2-PSK（`wpa-psk`）或开放 WiFi；纯 WPA3 或企业认证 WiFi 不在范围内。
- 只负责让树莓派连上 WiFi 链路，不处理需要网页登录的校园网门户。
- 热点是开放网络，仅用于配网；配网成功后会自动关闭。
- 依赖 NetworkManager + `dnsmasq-base`（安装脚本缺少时会用 apt 安装；需要树莓派能联网或本地缓存里有包）。
- 目前只在板载 `wlan0` 上验证。
