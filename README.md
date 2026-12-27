# 直递 Zhidi

[![Windows](https://github.com/Lontras121/zhidi-private/actions/workflows/windows.yml/badge.svg)](https://github.com/Lontras121/zhidi-private/actions/workflows/windows.yml)
[![iOS](https://github.com/Lontras121/zhidi-private/actions/workflows/ios.yml/badge.svg)](https://github.com/Lontras121/zhidi-private/actions/workflows/ios.yml)
[![Android](https://github.com/Lontras121/zhidi-private/actions/workflows/android.yml/badge.svg)](https://github.com/Lontras121/zhidi-private/actions/workflows/android.yml)

[中文](README.md) · [English](README_EN.md) · [最新版本](https://github.com/Lontras121/zhidi-private/releases/latest) · [架构说明](docs/ARCHITECTURE.md) · [更新记录](CHANGELOG.md)

直递是一个面向个人设备和受邀亲友的文件传输工具。它把 Windows、iPhone、iPad 和 Android 放在同一个清晰的发送流程里。

## 你可以做什么

- 在 Windows 文件资源管理器中选中文件，按可自定义的快捷键直接发给指定电脑
- 文件右键菜单提供「直递」级联菜单，可直接选择目标设备
- 将文件拖到直递里的电脑、手机或平板图标
- 从微信、相册、文件以及 Android 系统分享菜单选择直递
- 局域网优先直连，跨网络尝试 WebRTC / QUIC，必要时使用端到端加密转发
- 断点续传，接收完成后做 SHA-256 内容校验
- 同名文件逐字节比较。内容完全一致时保留原件，内容不同则另存，不覆盖旧文件
- 个人设备可以一次性配对
- 亲友使用各自账号，通过一次性邀请码加入。亲友每次发送文件都需要接收方确认

## 立即使用

### Windows

1. 打开[最新版本](https://github.com/Lontras121/zhidi-private/releases/latest)
2. 下载 Zhidi-Windows-x64.zip
3. 解压到准备长期保留的目录并运行 直递.exe
4. 打开「添加设备」，自己的电脑使用短码，手机和平板扫描二维码
5. 文件资源管理器选中文件，按 F1，或右键打开「直递」选择设备。快捷键和常用设备都能在「设置」中更改

Windows 版不需要安装 Git、Python 或 Android Studio。接收目录默认是系统“下载”。

### iPhone 和 iPad

苹果端需要本人签名。Windows 端的 AltServer、iTunes 和 Bonjour 只用于首次安装和每周刷新，不参与日常文件传输。

1. 连接设备并信任电脑
2. 在 AltServer 中安装 AltStore
3. 在直递 Windows 端点击「安装到手机」
4. 用相机扫码下载 Zhidi.ipa
5. 在 AltStore 的 My Apps 导入 IPA，并保留分享扩展
6. 打开直递，在「添加设备」里扫描电脑二维码

### Android

Android 版目前处于 1.2.0 开发阶段，支持 Android 10 及以上、主流 ARM64 设备。它支持 Android Sharesheet、微信相册文件分享、MediaStore Downloads 收件、Android Keystore、账号、亲友邀请码和逐次收件确认。

APK 由 GitHub Actions 构建。正式发布前会补充真机验证矩阵和签名安装包。

## 传输与隐私

直递不要求个人 VPS，也不把文件写入项目仓库。中继只转发加密后的数据块，服务方无法读取文件内容，但可以看到连接所需的网络地址和流量信息。账号模式只保存设备身份、昵称和受邀联系人，不上传通讯录。

当前版本仍有这些限制：

- 手机和电脑都必须在线，离线时不能代收
- iOS 个人签名受 Apple 的 7 天限制
- Android 厂商可能限制后台网络。长文件接收时请保持直递前台
- WebRTC 和公网中继的可用性取决于网络环境，实际速度需要按双方网络验证

## 项目结构

    windows/     WPF 桌面端、F1 资源管理器集成、QUIC/WebRTC/加密转发
    apple/       SwiftUI 主应用和 iOS Share Extension
    android/     Kotlin + Jetpack Compose Android 客户端
    tests/       协议、跨端、断点续传、桌面 UI 和分享路径测试
    docs/        架构、构建、发布和真机验证记录
    .github/     Windows、iOS、Android 工作流

## 开发

Windows 需要 .NET Framework 4.8、PowerShell 7 和 Python 3.13。苹果端需要 Xcode 16.4 和 XcodeGen。Android 端使用 JDK 17、Gradle 8.14+、Android Gradle Plugin 8.13.2 和 Android SDK 36。

    python windows/prepare.py
    ./windows/build.ps1
    ./tests/check.ps1
    python windows/pack.py build/app build/Zhidi-Windows-x64.zip

Android 端：

    cd android
    gradle assembleDebug

完整发布检查见 RELEASING.md。

## 迭代方式

- main 始终保持可构建
- 每个可下载版本使用一个 Git 标签，例如 v1.1.0
- Windows、iOS、Android 工作流分别编译和测试
- GitHub Actions 的临时构建产物默认保留 1 天
- 正式 Release 只保留 Windows ZIP、iOS IPA、Android APK 和 SHA256 摘要
- 用户配置、设备配对、证书、私钥和构建目录不会进入 Git
- 先提交代码和测试，再更新 CHANGELOG，最后由手动工作流创建 Release

## 许可

本项目使用 Apache-2.0 许可证。第三方组件和各自许可证见 NOTICE.txt。
