# Muse One

光影之间 · 发现好电影

TVBox 式个人媒体播放器，支持 iPhone / iPad / Mac / Apple TV。
不提供、不内置任何媒体内容与来源，用户导入自己的订阅源使用。

- 版本 1.1，完整版（三核：AVPlayer + mpv + VLC）
- 打包：GitHub Actions 云端编译，`ci/release.sh`
  - 当前模式：iOS Ad Hoc 直装（`ci/release-mode.txt` = adhoc）
  - 切 TestFlight：把 mode 改为 testflight
- 新仓库重建于 2026-12-23，旧仓库 muse-player 保留作存档。
