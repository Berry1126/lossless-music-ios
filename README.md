# LosslessMusic iOS（无损音乐 iOS 客户端）

无第三方依赖的原生 SwiftUI iOS 无损音乐客户端，支持多平台聚合搜索、高音质无损流媒体播放、本地渐进式预加载缓存、锁屏/蓝牙实时歌词显示、社区 VIP 共享池与云端歌单同步。

## 主要功能

- **多平台聚合发现与搜索**：支持网易云音乐、QQ音乐、酷狗音乐、酷我音乐、咪咕音乐与 B 站曲库搜索，涵盖热门榜单、精选歌单、热门歌手、专辑详情与链接解析。
- **高音质无损播放与本地预加载代理**：内置 `127.0.0.1` 本地渐进式缓存代理与 400 MB LRU 磁盘缓存，以单条全速连接边下边播，减少跨区无损流媒体卡顿，支持缓存后精确进度拖动与下一首后台自动预加载。
- **实时歌词与蓝牙/锁屏歌词**：支持 LRC / YRC 逐行与翻译歌词解析，播放中可在锁屏、灵动岛、控制中心、蓝牙/车载设备以及迷你播放器曲名位置实时显示当前歌词（可在设置中单独开关）。
- **双语界面**：内置简体中文与日语界面，自动读取 iOS 系统语言并默认使用简体中文，支持在「我的」页面手动切换语言。
- **社区 VIP 共享池**：支持查看各平台共享池状态与紧缺度，并提供免扫码 App Scheme 一键跳转授权（QQ 音乐 / 网易云音乐 / 酷狗 / 微信）以及备用二维码与 Cookie 提交。
- **云端同步与工具集成**：支持账号密码及 GitHub / LinuxDo OAuth 登录、听歌数据报告、我喜欢的音乐、自建/外部导入歌单同步与灰歌自动修复、OpenSubsonic 接入、一起听歌房，以及 FLAC / MP3 本地下载与系统「文件」App 导出。

## 安装方式

1. 前往本仓库 [Releases 页面](https://github.com/Berry1126/lossless-music-ios/releases) 下载最新版本发布的无签名包 `LosslessMusic-vX.Y.Z-unsigned.ipa`。
2. 使用 TrollStore、AltStore、SideStore 或其他自签名工具安装到 iPhone / iPad（要求 iOS 16.0 及以上）。

## 自动构建说明

本仓库配置了 GitHub Actions 工作流（[.github/workflows/build-ios-release.yml](.github/workflows/build-ios-release.yml)），**仅在发布新的 GitHub Release 时触发**，在云端 macOS 环境中通过 XcodeGen 与 `xcodebuild` 构建无签名 Release `.ipa` 及其 SHA-256 校验文件并自动上传至对应的 Release 页面。

## 致谢

- 衷心感谢 [https://dl.74520.xyz/](https://dl.74520.xyz/)（`@Yuyyy`）提供稳定强大的后端服务与无损音乐生态支持。
- 衷心感谢 [linux.do](https://linux.do/) 社区提供开放的技术交流环境与持续支持。
