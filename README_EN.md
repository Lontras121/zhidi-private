# Zhidi

[中文](README.md) · [English](README_EN.md) · [Latest release](https://github.com/Lontras121/zhidi-private/releases/latest) · [Architecture](docs/ARCHITECTURE.md) · [Changelog](CHANGELOG.md)

Zhidi is a personal-device and invited-contact file transfer app for Windows, iPhone, iPad, and Android.

## Highlights

- Press the configurable shortcut in Windows File Explorer to send the current selection to the chosen computer
- Use the cascading “直递” context-menu entry to choose a device without opening the main window
- Drag files onto a computer, phone, or tablet tile
- Share files from WeChat, Photos, Files, and the Android Sharesheet
- Android and iPhone/iPad interfaces offer Chinese and English language selection
- Windows can check the public Release at startup, verify its SHA-256, and install it when idle
- Prefer LAN direct connections. Try QUIC / WebRTC across networks and fall back to encrypted relay
- Resume interrupted transfers and verify completed files with SHA-256
- Compare same-name files byte by byte. Identical content keeps the existing file, different content is saved separately
- Pair personal devices once
- Invite contacts with their own account. Every contact transfer requires receiver approval

## Quick start

Download the latest public release from GitHub Releases. Windows only needs the extracted ZIP. Git, Python, Android Studio, and a personal VPS are not required on the target computer.

The iOS build requires personal signing with AltServer and AltStore. Android 1.2.0 is in active development and targets Android 10+ on mainstream ARM64 devices. The Android workflow produces a short-lived debug APK artifact.

## Architecture

See docs/ARCHITECTURE.md for the protocol, storage boundaries, account invitations, and platform-specific integration.

## Development

- Windows: .NET Framework 4.8, PowerShell 7, Python 3.13
- iOS: Xcode 16.4 and XcodeGen
- Android: JDK 17, Gradle 8.14+, AGP 8.13.2, Android SDK 36

Chinese users can start with README.md.

## Contributing

Small, focused pull requests are preferred. Add a regression test for protocol or storage changes. Do not commit personal device files, signing keys, credentials, generated build output, or private contact data.

## License

Apache-2.0. Third-party notices are listed in NOTICE.txt.
