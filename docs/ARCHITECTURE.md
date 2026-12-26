# 直递架构说明

## 设计目标

直递把文件传输分成平台层、设备关系层和协议层。Windows、iOS、iPadOS 和 Android 使用同一个长度前缀 JSON 控制协议和 SHA-256 文件校验。

## 项目结构

    windows/     WPF、资源管理器 F1、QUIC、WebRTC、加密转发
    apple/       SwiftUI 主应用和 iOS Share Extension
    android/     Kotlin、Compose、Android Sharesheet、MediaStore
    tests/       协议、跨端、断点续传、桌面 UI 和账号关系测试
    docs/        架构、Android、发布和真机验证说明

## 连接路径

1. 同一局域网优先使用直连
2. 跨网络尝试 QUIC 或 WebRTC
3. 直连失败时使用端到端加密转发
4. 接收端完成 SHA-256 和一次性 challenge 校验后才提交文件

转发服务只能看到连接所需的网络信息和加密数据块，不能读取文件内容。

## 个人设备

- 一次性二维码或短码包含临时设备信息和随机 token
- token 只使用一次，过期后失效
- 双方使用 HMAC 计算长期会话密钥
- Windows 使用当前账户 DPAPI，iOS 使用 Valet 或应用私有保护，Android 使用 Android Keystore

## 亲友账号

- 每个人建立自己的账号身份和恢复码
- 邀请码包含一次性 token、邀请方签名和设备信息
- 加入前显示昵称和账号 ID 前缀，由邀请方确认
- 亲友每次发文件都弹接收确认，拒绝不会创建最终文件
- 联系人关系保存在本地，不自动上传通讯录

## 文件生命周期

发送端边读边计算 SHA-256。接收端先创建临时或 MediaStore pending 文件。中断保留已接收前缀，下一次从 offset 继续。校验成功后才改为正式文件。同名文件逐字节比较，完全一致时复用原件，内容不同则另存。

## Android 特殊处理

Android 10+ 通过 ACTION_SEND 和 ACTION_SEND_MULTIPLE 接收分享 URI。应用只使用分享方授予的临时读取权限，不申请全盘文件权限。收件写入 MediaStore Downloads，未完成时使用 IS_PENDING，校验成功后提交。长文件发送使用 dataSync 前台服务。

## 测试边界

本地和 CI 测试验证协议、字节内容、同名处理、断点续传、账号邀请和 UI。它们不替代异地测速、物理 Android 后台策略和 iOS 签名验证。
