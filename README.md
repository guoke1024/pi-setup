# Pi Setup

给树莓派加一个“手机/电脑连热点 → 填 WiFi → 树莓派自动连上”的配网工具。
不重烧系统、不动原有 WiFi 配置：断电重启触发（连续两次快速上电断电，第三次上电自动开热点），连上开放热点 `PiSetup-XXXX` 后在浏览器里填 WiFi 名称和密码即可。

## 目录结构

| 路径 | 内容 |
|------|------|
| `pi-provision/` | 树莓派端程序：开机计数、热点/网页门户、systemd 服务、安装/卸载脚本（详细说明见 `pi-provision/README.md`） |
| `app/` | Windows / Android 控制界面（Flutter）：通过 SSH 查看状态、开关配网热点、安装 / 卸载配网程序（说明见 `app/README.md`） |

构建产物 `pi-provision.tar.gz`（由 `pi-provision/` 打包）不纳入版本管理，需要时用 `tar -czf pi-provision.tar.gz pi-provision/` 重新生成（见下面“安装”）。

## 安装

### 方式一：一行命令（GitHub Release，推荐）

在树莓派上（已联网、能 SSH / 有终端）执行：

```bash
curl -fsSL https://raw.githubusercontent.com/guoke1024/pi-setup/main/get.sh | sudo bash
```

脚本会从最新 Release 下载 `pi-provision.tar.gz`、按 `SHA256SUMS` 校验、解压并运行 `install.sh`。
也可以先把脚本下载下来再跑：`curl -fsSLO https://raw.githubusercontent.com/guoke1024/pi-setup/main/get.sh && sudo bash get.sh`。
Release 页面里同时附带 Windows / Android 客户端压缩包，可以直接下载。

### 方式二：客户端一键安装

用桌面 / 手机客户端（`app/`）连接树莓派后点“安装 / 修复配网程序”，客户端已内置压缩包（`app/assets/pi-provision.tar.gz`），不需要手动生成或拷贝。

### 方式三：手动 scp（在电脑上执行）

压缩包 `pi-provision.tar.gz` 是打包产物，仓库里不直接带。在项目根目录执行（Windows 10+ 自带 `tar`，macOS / Linux 一样）：

```powershell
tar -czf pi-provision.tar.gz pi-provision
```

再传到树莓派执行安装（把 `<用户名>`、`<树莓派IP>` 换成你自己的）：

```powershell
scp .\pi-provision.tar.gz <用户名>@<树莓派IP>:/tmp/
ssh -t <用户名>@<树莓派IP> "rm -rf /tmp/pi-provision && tar -xzf /tmp/pi-provision.tar.gz -C /tmp && sudo bash /tmp/pi-provision/install.sh"
```

也可以不打包，直接传源码目录：

```powershell
scp -r .\pi-provision <用户名>@<树莓派IP>:/tmp/
ssh -t <用户名>@<树莓派IP> "sudo bash /tmp/pi-provision/install.sh"
```

## 触发配网热点

**自动**：树莓派开机后 60 秒内连不上任何 WiFi / 有线网络时，会自动打开热点 `PiSetup-XXXX`。

**手动**（已连网但想重新配网）：等树莓派正常开机约 42 秒以上（计数归零）后：

1. 断电，上电；**等绿色指示灯开始闪烁后**再数约 10 秒，拔电。
2. 再上电，同样等绿灯闪烁后数约 10 秒，拔电。
3. 第三次上电，等约 15–20 秒，手机/电脑连接热点 `PiSetup-XXXX`（安装时打印的名称）。
4. 浏览器打开 `http://192.168.4.1/`，填写要连的 WiFi 名称和密码，点“连接并保存”。成功后树莓派重启并自动连上新 WiFi。

## 当前状态

- [x] 树莓派端断电触发配网（安装、热点、网页门户、连 WiFi、失败重试）——已实测通过
- [x] 开机 60 秒内连不上任何网络时自动打开配网热点（v0.2.3）
- [x] 通过 WiFi 用 SSH 登录验证（`wlan0:connected:pi-setup-wifi`，计数归零）
- [x] Flutter Windows + Android 控制界面（v0.2.0：SSH 连接、设备概览、配网页面、设置）
- [ ] 用控制台应用对真实树莓派做一轮完整回归（启动 / 关闭热点、安装 / 卸载配网程序、重启）

## 已知限制

- 只支持 WPA2-PSK 或开放 WiFi；WPA3 纯模式、企业认证 WiFi、网页认证校园网门户不支持。
- 热点仅用于配网，配网成功后自动关闭。
- 依赖 NetworkManager 与 `dnsmasq-base`；目前只在板载 `wlan0` 上验证。
