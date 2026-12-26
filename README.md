# 直递

在自己的 Windows 电脑、iPhone 和 iPad 之间传送原文件。配对后不需要登录传输账号，不建个人文件服务器。

[下载最新版](https://github.com/Lontras121/zhidi-private/releases/latest) · [Windows x64 压缩包](https://github.com/Lontras121/zhidi-private/releases/latest/download/Zhidi-Windows-x64.zip) · [更新记录](CHANGELOG.md)

## 日常互传

- 两台 Windows 电脑各打开直递，在「添加设备」里显示和输入同一个一次性短码。另一台电脑只需解压 Windows 包，不需要 Git、Python 或苹果软件。
- 在资源管理器选中文件按 **F1**。只有一台配对电脑时直接发送。多台设备在设置里指定目标一次，也可拖到设备图标。F1 仅在资源管理器中启用，可改键或关闭。
- 苹果设备打开微信附件、相册或文件，在系统分享菜单选择直递。安装时须保留分享扩展。个人签名和无线刷新步骤见 Windows 包内的「安装与使用」。
- 更新时从托盘退出，覆盖原程序目录后重新打开。配对资料保存在当前 Windows 用户的 LocalAppData 下。切勿将该目录提交到仓库或复制给另一台电脑。

## 开发与发布

Windows 客户端在 windows 目录，测试在 tests 目录。苹果客户端使用 SwiftUI，包含主应用和系统分享扩展。两端共用流式文件协议。

在 Windows x64 上使用 PowerShell 7、Python 3、.NET Framework 4.8 构建。

    python windows/prepare.py
    ./windows/build.ps1
    ./tests/check.ps1
    python windows/pack.py build/app build/Zhidi-Windows-x64.zip

Windows 工作流可按需构建和测试，云端临时产物保留一天。苹果端在 macOS 上运行 apple/Build.sh，由 XcodeGen 生成工程并构建未签名 IPA。正式版本使用 Git 标签和私有 Releases 分发。测试方法、版本号和发布检查见 [发布说明](RELEASING.md)。

## 组件与职责

| 上游 | 用途 |
| --- | --- |
| [iroh-ffi 2.0.0](https://github.com/n0-computer/iroh-ffi) | QUIC 连接、对端身份、网络路径选择 |
| [datachannel](https://github.com/szabolcsdombi/datachannel) 与 [libdatachannel](https://github.com/paullouisageneau/libdatachannel) | 配对电脑间的备用 WebRTC 直连，多文件复用同一条连接 |
| [CodeScanner 2.5.2](https://github.com/twostraws/CodeScanner) | SwiftUI 扫码入口 |
| [Valet 5.1.1](https://github.com/square/Valet) | iOS 钥匙串。签名不提供对应能力时使用启用完全文件保护的应用私有目录 |
| [python-zeroconf](https://github.com/python-zeroconf/python-zeroconf) 与 [ifaddr](https://github.com/ifaddr/ifaddr) | 电脑短码的局域网发现与配对 |
| [Segno 1.6.6](https://github.com/heuer/segno) | Windows 本机生成二维码 |
| [PyCryptodome 3.24.2](https://github.com/Legrandin/pycryptodome) 与 Apple CryptoKit | AES-GCM、HMAC 和 SHA-256 |
| [Piping Server](https://github.com/nwtgck/piping-server) | 双方同时在线时，在无法直连的网络间转发密文 |

分享扩展参考了 [CrocApp 的文件接收流程](https://github.com/bakirgdev/CrocApp/blob/v1.4.4/app/CrocShare/ShareStager.swift)。在系统回调返回前取得临时文件副本，独立处理 URL 与文件表示。接收方只在完整性校验后重命名，重名时保留原文件。未传完的文件可通过再次发送尝试续传。

## 使用边界

只给自己的设备扫描一次性配对码。配对后的电脑会自动收件。在电脑端右键设备可以取消配对。收发时主程序需要在线，Windows 关闭窗口后留在托盘。Apple 端接收时需在前台，系统分享发送时不要提前关闭页面。

优先直连。公开网络服务可以看到连接时间、流量与网络地址，服务可用性和速度不保证。未配置私人服务器或网盘。共享菜单与主程序可能因个人签名权限隔离而需要分别配对。
