# Beason Capture

支持 Mac 截图编辑、滚动截图和文字提取，也可通过 ADB 给 Android 手机截图和录屏。

**[下载 0.2.9 预览版 DMG](https://github.com/beasonxu/wxShot/releases/tag/beason-capture-v0.2.9)** · [官网](https://capture.beasonapps.com/) · [中文官网](https://capture.beasonapps.com/zh/)

适用于 macOS 14 及以上（Apple 芯片和 Intel）。安装前先退出旧版，再将 Beason Capture 拖入「应用程序」。此预览版未获 Apple 公证，macOS 可能提示或拦截。

[wxShot](https://github.com/ntfstool/wxShot) 的独立 MIT fork；原版可保留。这个版本不连接上游更新与遥测服务。

- **⌃⌥⌘S**：通过 ADB 截取 Android 屏幕，打开原有编辑器并显示完整画面；复制和保存保留原始分辨率。
- **⌃⌥⌘R**：开始/停止 Android 录屏。菜单栏手机按钮录制时变红，选完设备和保存目录后倒数 3 秒再开始；倒数时再按录屏快捷键可取消，录制中再按则停止并保存 MP4。单段最长 3 分钟，不录声音。菜单可在 Finder 显示上次的文件。
- 支持已授权的 USB 或无线调试。每次截图或开始录屏前都选择设备（只有一台时也要确认）；停止录屏无需选设备。没有授权不会截图。受 Android 系统保护的内容仍可能显示黑屏。
- 用 `scripts/build.sh` 本机打包 `dist/Beason Capture.app`。与原版一起运行时，若两者都配置默认 ⌥A，同一个 Mac 截图快捷键只能由一个应用注册；手机快捷键不受影响。

**Mac 顶部菜单：**点击右上角的 Beason Capture 相机图标，原有「截图」「截全屏」下方有 Android 截图和录屏，不用打开设置。设置窗口的 Android 菜单、单独的手机图标和快捷键也仍可使用。快捷键可在「设置 → 快捷键」修改。

- 菜单栏图标看不到时，从 Finder 再打开 Beason Capture 即可进入设置；点右上角「退出 Beason Capture」或按 ⌘Q。「退出其他应用」可以选择单个 Mac 应用请求正常退出，不强制结束。

[发布记录](https://github.com/beasonxu/wxShot/releases) · [上游 wxShot 使用说明](https://github.com/ntfstool/wxShot) · [MIT 许可证](LICENSE)
