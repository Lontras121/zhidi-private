# 贡献指南

## 先读这些文件

- README.md 了解用户流程
- docs/ARCHITECTURE.md 了解传输和身份边界
- RELEASING.md 了解版本和发布
- NOTICE.txt 了解第三方组件

## 提交要求

- 一个提交只解决一个问题
- 协议、存储、账号和分享路径改动必须补回归测试
- 不提交设备配置、个人文件、签名密钥、账号凭据、构建产物或 Android keystore
- 界面修改要提供至少一张最终渲染截图或自动化视觉检查结果
- 不把本机路径写入 README、测试输出和日志

## 平台测试

Windows 改动运行 tests/check.ps1。Android 改动运行 Android 工作流并注明是否完成真机测试。iOS 改动运行 macOS 工作流和模拟器检查，不能把模拟器结果写成物理设备结果。
