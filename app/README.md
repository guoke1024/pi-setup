# Pi Setup 控制台（Flutter）

通过 SSH 管理树莓派上的配网程序（`pi-provision`），一个工程同时出 Windows 桌面版和 Android 版。

## 功能（v0.2.0）

- 连接：填 IP、用户名、密码（可记住密码，明文存在本机 `SharedPreferences`），首次连接记录主机指纹（TOFU），指纹变化会拒绝连接。
- 概览：主机名、型号、系统、内核、运行时间、内存、存储、IPv4 地址、连接状态、配网计数 / 服务状态。
- 配网：启动 / 关闭热点、安装 / 修复配网程序（应用自带 `assets/pi-provision.tar.gz`，上传到 `/tmp` 后执行 `install.sh`）、卸载配网程序、查看 `history.log`。
- 设置：连接信息、清除主机指纹、重启树莓派、断开连接。

## 使用

打开应用 → 填树莓派的 IP（网线直连电脑时一般是 `192.168.137.16`；已连 WiFi 时用 TreePi 的 WiFi IP）→ 填 Linux 用户名和密码 → 连接。

## 构建

```powershell
cd D:\projects\pi-setup\app
flutter pub get
flutter analyze
flutter test
flutter build apk --release       # build\app\outputs\flutter-apk\app-release.apk
flutter build windows --release   # build\windows\x64\runner\Release\pi_setup_app.exe
```

注意：Android Gradle 插件和 Windows 的 Flutter 工具在**含非 ASCII 字符的项目路径**下会报错（本仓库在 `D:\projects\` 下）。构建时建一个纯英文目录链接再从那里构建：

```powershell
cmd /c mklink /J D:\pi-setup-link "D:\projects\pi-setup"
cd D:\pi-setup-link\app
flutter build windows --release
flutter build apk --release
```

首次构建需要联网：Gradle 缓存到 `GRADLE_USER_HOME`（`E:\gradle-home`）、Dart 包缓存到 `PUB_CACHE`（`E:\pub-cache`）。

## 目录

- `lib/main.dart`：入口，读取 SharedPreferences 后启动 `PiSetupApp`。
- `lib/ssh_service.dart`：`dartssh2` 封装（连接、上送指纹校验、执行命令、sudo、SFTP 上传）。
- `lib/home_page.dart`：连接页 + 三个 Tab（概览 / 配网 / 设置）。
- `assets/pi-provision.tar.gz`：树莓派端配网程序的打包副本（由 `..\pi-provision` 重新打包覆盖，见根 README）。

## 已知限制

- 仅支持 SSH 密码登录（不支持密钥 / 二次认证）。
- “记住密码”为明文存储，仅适合个人设备；不勾选则只在内存里用一次。
- 配网程序依赖树莓派端的 `NetworkManager`、`dnsmasq-base`（`install.sh` 会自动安装）。
