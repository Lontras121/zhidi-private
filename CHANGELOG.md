# 更新记录

## v1.2.2 · Windows 更新连接修复

- 自动更新检查固定使用 TLS 1.2，兼容启用较严格系统安全策略的 Windows。

## v1.2.1 · Windows 自动更新

- Windows 启动时可自动检查公开 Release，空闲时下载并安装新版本。
- 更新包下载后先校验 SHA-256，再替换程序文件，用户配置和配对数据保存在程序目录之外。

## v1.2.0 · Windows 快捷发送与 Android 客户端开发版

- 增加 Kotlin + Jetpack Compose Android 客户端目录和 Android Sharesheet 入口。
- Windows 快捷键改为可编辑，支持 F1–F24、字母、数字以及 Ctrl、Alt、Shift 组合。
- Windows 文件右键菜单增加「直递」级联菜单，可选择已配对设备或打开设备选择窗口。
- Windows 设置增加启动时自动检查并安装更新，下载包会校验 SHA-256 后再替换程序文件。
- 支持 Android 10+ 的 MediaStore Downloads 收件、Android Keystore 身份和前台发送服务。
- 账号与亲友邀请码协议已和 Windows 互操作测试。
- APK 仍是 GitHub Actions 的开发构建，尚未完成物理 Android 设备矩阵。

## v1.1.0 · Windows 快速发送

- 在文件资源管理器中选中文件按 F1 直接发送。仅有一台配对电脑时自动选中它。多台电脑可在设置里指定目标设备。
- 支持多标签资源管理器，只读取当前活动标签的选中项。快捷键可更换、关闭，不改变 PixPin 的按键。
- 改用浅色界面和设备插图。直接拖到电脑、手机或平板图标即可发送。收发记录、设置和下载位置可从首页打开。
- 发行包放在公开 GitHub Releases。设置内可打开最新版本。配对数据与程序目录分开保存。
- iPhone 和 iPad 继续使用 1.0（构建 3）的未签名安装包。这一版 Windows 更新无需重装苹果端。

## 初始版本 · 本地试用

- Windows、iPhone 和 iPad 互传文件，支持分享扩展、扫码和电脑短码配对。
- 支持 QUIC、Windows 间的 WebRTC 与加密转发、断点续传、接收校验及同名文件的内容比较。
- 该阶段没有单独发布的 Windows 发行包。
