# Android 适配

Android 客户端目录已经纳入主项目，目标 Android 10+，最低 SDK 29，目标 SDK 36。

## 首个开发版本

- Jetpack Compose UI
- Android Sharesheet 单文件和多文件分享
- MediaStore Downloads 收件
- Android Keystore 设备身份
- 个人设备配对和亲友账号邀请
- 前台服务维持发送

## 构建

需要 JDK 17、Gradle 8.14+、Android SDK 36。

    cd android
    gradle assembleDebug

APK 由 GitHub Actions 的 Android 工作流构建。正式签名包需要在受控发布环境中配置签名密钥。

## 真机检查表

- 微信文件、照片多选、文件管理器 URI
- 电脑到 Android、Android 到电脑双向传输
- 大文件和中断后续传
- 亲友拒绝请求后下载目录没有未完成文件
- 锁屏、切后台、厂商省电策略
