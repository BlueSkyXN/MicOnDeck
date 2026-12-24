# MicOnDeck · 麦就位

让附近的 iPhone 出现在 Mac 的麦克风列表里。MicOnDeck 是一款原生 Swift 菜单栏工具，适用于能发现 iPhone、却因缺少本机音视频输入而无法列出连续互通麦克风的 Mac。

[下载最新标准版](https://github.com/BlueSkyXN/MicOnDeck/releases/latest) · [构建与测试](#本地开发) · [GPL-3.0-only](LICENSE)

标准版提供 Apple Silicon 和 Intel 通用安装包。下载 DMG 后，将 `MicOnDeck.app` 拖入「应用程序」。当前构建采用本地签名，尚未通过 Apple 公证，macOS 可能会阻止直接打开。也可以从源码构建，无需关闭 SIP。

## 使用

1. 准备 macOS 15 或更高版本，以及符合 [Apple 连续互通要求](https://support.apple.com/zh-cn/102546) 的 iPhone。登录同一个启用双重认证的 Apple 账户，打开 Wi-Fi、蓝牙和「连续互通相机」，让锁定的手机靠近 Mac。
2. 打开 `MicOnDeck.app`。标准版首次使用时点击「下载并配置」即可从 [usbip-macos 官方发布页](https://github.com/karstx/usbip-macos/releases/tag/v0.1.0) 获取原作者的签名组件。已有 `usbip.app` 或原始 `usbip-0.1.0.dmg` 时可以直接选择文件。离线自用版跳过此步。
3. 点击菜单栏的**手机图标**，开启「iPhone 无线麦克风」。系统发现手机可能需要几十秒。
4. 看到「iPhone 已就位」后，点「将 iPhone 设为系统输入」，或在会议、录音软件中直接选择 iPhone 的麦克风。**MicOnDeck (Silent) 是静音占位设备，选它没有声音。**
5. 要停止收音，请关闭相关 App 的输入或离开系统「声效 → 输入」页面。保持开关开启即可待命。关闭开关或退出 MicOnDeck 会断开模拟设备，系统列表更新可能略有延迟。

登录启动、自动启用和没有其他输入时自动选择 iPhone 默认关闭。连接中断自动重试默认开启，连续失败后停止。打开菜单栏的「设备诊断」可检查本机端口、辅助进程和当前系统输入。

![MicOnDeck 应用图标和浅色、深色菜单栏里的五种常见状态](docs/Icons.png)

手机内的对勾表示设备已就绪。只有当 Core Audio 报告 iPhone 输入正在运行时才显示波形。波形仅表示使用状态，不显示声音电平。系统隐私指示灯仍由 macOS 管理。

## 组件与安装

- **标准版**不包含第三方二进制。用户确认下载后才连接 GitHub。下载和本地导入的 DMG 都会在只读挂载前校验大小和 SHA-256。提取的客户端通过签名和系统检查后保存到 `~/Library/Application Support/MicOnDeck/Components/v0.1.0/usbip.app`，以后直接复用。选择现有 App 则只记住其位置。已在「应用程序」或 MicOnDeck 旁边的客户端也会自动识别。
- **离线自用版**优先使用 `Contents/Helpers/usbip.app`，只需移动并打开一个 MicOnDeck.app。自用包保留独立客户端的签名和授权，不用于对外分发。两个版本共用相同的设置，运行其中一个即可。
- 标准版配置失败时可以重试或选择本地文件。退出应用后可单独移除上述 Components 下的组件；自行选择的文件和原有应用不会随之删除。

## 工作原理

在部分无内建摄像头和麦克风的 Mac 上，连续互通服务发现附近的 iPhone 后仍可能跳过设备发布。MicOnDeck 在 IPv4 回环地址的动态端口上提供一个 USB/IP 复合设备，包含 USB 全速视频控制接口和单声道静音输入。外部客户端通过其自身的签名和授权将设备接入 macOS。模拟设备不提供可用的摄像头画面或真实声音。

iPhone 音频由 macOS 原生连续互通处理。MicOnDeck 不读取麦克风样本，也不录音。它用 Core Audio 查看可用输入、设备运行状态和默认输入，无需 Python、管理员权限、内核扩展或关闭 SIP。应用只接受已验证的原版 v0.1.0 客户端，启动前检查可执行文件摘要、签名身份、USB 授权和系统安全评估。

## 兼容性和限制

- 最低部署目标为 macOS 15.0，打包脚本生成 Apple Silicon 和 Intel 通用应用。已在 Apple Silicon Mac mini 的 macOS 27.0 上验证设备发布和输入切换。macOS 15、26、Intel Mac 和 Mac Studio 仍需真机验证。
- 设备发布依赖 macOS 的内部判断，系统升级可能改变行为。手机解锁、来电或移出蓝牙范围可能中断会话。日常结束收音优先使用 Mac 端的应用控件。
- 若一直等待，请检查 iPhone 是否锁定、两台设备是否满足连续互通条件，再点「重新连接」。在手机上主动断开后，Apple 可能要求重新接入手机。
- 若会议软件无声，请在该软件内重新选取 iPhone。部分软件独立保存输入选项，不跟随系统默认设置。

## 本地开发

需要 macOS、Swift 6、macOS 15 或更新 SDK。项目使用 Swift Package Manager，无需下载 Swift 包依赖。

```sh
swift build --product MicOnDeck
bash Scripts/test.sh
bash Scripts/package.sh
```

标准版输出到 `dist/`。如果已有官方 v0.1.0 客户端，可以选择在本机生成离线自用版，输出单独保存在 `local/Offline/`。脚本只签署外层应用，校验第三方可执行文件和授权描述文件的一致性。MicOnDeck 自身采用 ad hoc 本地签名，尚未进行 Developer ID 签名或公证。

```sh
bash Scripts/package.sh --personal /Applications/usbip.app
```

默认测试离线运行。以下可选测试会使用临时目录验证镜像导入、损坏恢复和真实网络下载，不运行第三方程序，也不修改正式组件目录。

```sh
MICONDECK_TEST_DMG="/path/to/usbip-0.1.0.dmg" MICONDECK_TEST_DOWNLOAD=1 bash Scripts/test.sh
```

如需真机验证，先退出其他模拟工具，再运行下列命令。它会临时接入一个模拟设备，等待最多 90 秒并撤销连接，不会主动选择输入或打开麦克风。macOS 可能暂时将新增的 USB 设备设为默认输入。

```sh
swift run DeviceCheck /Applications/usbip.app
```

- `Sources/MicOnDeck` 包含 SwiftUI 面板、AppKit 菜单栏、设置与连接状态管理。
- `Sources/MicCore` 包含本地 USB/IP 服务、设备描述符、外部客户端校验与 Core Audio 管理。
- `Tests/MicCoreTests` 覆盖设备枚举、协议边界、静音输入及选择规则。

## 许可证

MicOnDeck 采用 [GPL-3.0-only](LICENSE)。参考实现及独立客户端信息见 [第三方说明](THIRD_PARTY_NOTICES.md)。
