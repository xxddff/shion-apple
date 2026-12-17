# Shion for Apple (`shion-apple`)

面向 **Shion Agent Protocol (`v1.0`)** 的 **Swift 6 + SwiftUI 全平台原生客户端**（支持 macOS 14+ 与 iOS / iPadOS 17+）。

本项目定位为轻量级、零 Electron 依赖的纯原生协议渲染器与系统级交互终端（常驻内存 `< 60 MB`），严格遵循 Swift 6 并发安全模型（`Sendable`、`actor`、`@MainActor @Observable`）：

- **macOS 原生桌面体验**：菜单栏状态驻留（`MenuBarExtra`）、`Option+Space` 全局快捷键呼出的毛玻璃无边框随手问浮窗（`NSPanel` + `NSVisualEffectView`），以及三栏式 `NavigationSplitView` 主工作区（**收件箱卡片与一键撤回**、**多分支会话与多模型并排对比**、**长周期盯梢与参考资料架**）。
- **iOS / iPadOS 全功能移动终端**：与桌面端共享核心 SwiftUI 视图层（紧凑屏幕自动适配三标签 `TabView`，iPadOS 保持三栏分屏），内置系统级分享扩展（**Share Extension**，支持语音录音、文档与链接的 `16 MB` 流式分片上传）与可交互远程推送通知扩展（**APNs Notification Service Extension** + `UNNotificationCategory`），借助 App Group 共享钥匙串（`group.org.shion.shared`）在锁屏后台直连 REST 接口完成卡片审批或静默操作撤回。
- **契约驱动强类型通信**：所有网络信封与业务状态模型均由权威契约 [`protocol/shion-protocol.schema.json`](protocol/shion-protocol.schema.json)（JSON Schema Draft 2020-12）零依赖自动生成为 `Codable, Sendable, Equatable` Swift 类型，支持基于单调递增游标（`last_event_cursor`）的 WebSocket 断线自动追帧回放。
- **原生多语言国际化（`zh-Hans` / `ja` / `en`）**：内置标准 `.lproj/Localizable.strings` 资源包（**简体中文 `zh-Hans`**、**日本語 `ja`**、**English `en`**），开箱自动识别 macOS / iOS 系统语言偏好（`跟随系统`），同时支持在连接设置页、顶部工具栏地球仪菜单及 macOS 菜单栏中**零重启实时切换界面语言**，并通过共享 App Group `UserDefaults` 同步至 Share Extension 与 Notification Service Extension。

---

## 仓库目录结构

```text
shion-apple/
├── protocol/
│   └── shion-protocol.schema.json        # 权威通信协议契约 (JSON Schema Draft 2020-12, v1.0)
├── scripts/
│   └── codegen_swift.py                  # 零第三方依赖 Swift 6 Codable/Sendable 代码生成器
├── Package.swift                         # Swift 6.0 Package 定义 (库与测试 Target)
├── project.yml                           # XcodeGen 多平台应用与扩展工程规范
├── Sources/
│   ├── ShionProtocol/                    # 自动生成的强类型协议模型 (GeneratedProtocol.swift)
│   ├── ShionKit/                         # WebSocket/REST 传输层、App Group 钥匙串、状态归约器、多语言引擎与扩展支撑层
│   │   └── Resources/{en,zh-Hans,ja}.lproj/Localizable.strings
│   └── ShionUI/                          # macOS / iOS / iPadOS 跨平台共享 SwiftUI 界面组件与实时语言切换器
├── Apps/
│   ├── ShionMac/                         # macOS 主应用、菜单栏组件与 Option+Space 悬浮 NSPanel
│   ├── ShionIOS/                         # iOS / iPadOS 主应用与锁屏通知后台回调代理
│   ├── ShionShareExtension/              # iOS 系统分享面板扩展 (16 MB SHA-256 流式分片上传)
│   └── ShionNotificationExtension/       # iOS APNs 可交互通知服务扩展 (动态注入快捷审批按钮)
├── Tests/
│   ├── ShionProtocolTests/               # 协议编解码往返、状态机归约、传输层与钥匙串单元测试
│   └── ShionUITests/                     # 跨平台工作区视图逻辑、三语键位 100% 对齐校验与 @2x 多语言高分屏快照渲染测试
└── .github/workflows/ci.yml              # macos-15 契约同步校验、Swift 测试、高分屏快照导出与无签名构建 CI
```

---

## 协议模型代码生成

修改 [`protocol/shion-protocol.schema.json`](protocol/shion-protocol.schema.json) 后，运行以下脚本重新生成 `Sources/ShionProtocol/GeneratedProtocol.swift`：

```bash
# 生成最新 Swift 6 协议模型代码
python3 scripts/codegen_swift.py

# 仅检查生成产物是否与 Schema 完全同步（CI 门禁使用，零差异返回 0）
python3 scripts/codegen_swift.py --check
```

---

## 本地构建与测试指南

环境要求：**macOS 14.0+**、**Xcode 16.0+**（Swift 6.0 工具链）以及可选的 **[XcodeGen](https://github.com/yonaskolb/XcodeGen)**（用于生成多 Target `.xcodeproj`）。

### 1. Swift Package 编译与单元测试

无需开发者签名证书即可直接编译核心库并运行全部单元测试：

```bash
swift build
swift test --parallel

# 可选：通过 SwiftUI 原生 @MainActor ImageRenderer 导出全部 en / zh-Hans / ja 三语 @2x 高分屏工作区 PNG 快照（无需屏幕录制 TCC 权限）
SHION_RENDER_SNAPSHOTS_DIR=./screenshots swift test --parallel
```

---

## 多语言国际化与模拟器预览启动参数

客户端及内嵌扩展原生覆盖 **简体中文 (`zh-Hans`)**、**日本語 (`ja`)** 与 **English (`en`)**：

- **自动语言识别与实时热切换**：`ShionLocaleManager` 默认采用 `system`（跟随系统 `Locale.preferredLanguages` 自动映射 `zh* -> zh-Hans`、`ja* -> ja`、其余回退 `en`），用户可在应用内随时切换 `跟随系统 / 简体中文 / 日本語 / English`，SwiftUI 视图树与 CJK 字形（`PingFang SC` / `Hiragino Sans`）无需重启即时刷新。
- **模拟器与预览语言覆盖参数**：`ShionIOS` 与 `ShionMac` 支持 `--shion-demo-preview` 配合 `--shion-lang <zh-Hans|ja|en>`（或环境变量 `SHION_LANG`）启动指定语言的演示数据与界面，便于自动化截图与多语言视觉回归验证：

```bash
xcrun simctl launch booted org.shion.ios --shion-demo-preview --shion-lang zh-Hans
xcrun simctl launch booted org.shion.ios --shion-demo-preview --shion-lang ja
```

### 2. 生成 Xcode 工程并执行无签名应用构建

仓库通过 [`project.yml`](project.yml) 管理多平台应用与内嵌 App Extensions，默认支持在无付费签名证书环境下完成本地与 CI 编译验证：

```bash
# 安装 XcodeGen（如尚未安装）并生成 ShionApple.xcodeproj
brew install xcodegen
xcodegen generate

# 无签名编译 macOS 原生应用 (ShionMac)
xcodebuild \
  -project ShionApple.xcodeproj \
  -scheme ShionMac \
  -configuration Debug \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

# 无签名编译 iOS 模拟器主应用及内嵌分享/通知扩展 (ShionIOS + App Extensions)
xcodebuild \
  -project ShionApple.xcodeproj \
  -scheme ShionIOS \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build
```

---

## GitHub Actions CI 与可选真机签名配置

每一次 `push` 与 `pull_request` 均会在 GitHub Actions `macos-15` 环境中自动执行 [`.github/workflows/ci.yml`](.github/workflows/ci.yml)，依次校验协议代码生成一致性、`swift build`、`swift test --parallel`（含 `en` / `zh-Hans` / `ja` 三语词条 100% 完整性校验，并同步导出英、中、日三语收件匣卡片深/浅色、多分支多模型并排对比、速问浮窗、长周期守望与资料架及 iOS 紧凑视图 `@2x` PNG 快照）、`ShionMac` / `ShionIOS`（含内嵌 App Extensions）无签名完整构建，以及启动 iPhone 16 Pro 模拟器分别以 `en`、`zh-Hans`、`ja` 抓取 `ShionIOS.app` 实机运行截图（共 21 张高分屏 PNG）并上传为 `shion-ui-screenshots` 构建产物（Artifact）。

若后续需要启用自动化 **iOS TestFlight 真机分发** 与 **macOS 公证版（Notarized Release）** 构建，可在 GitHub 仓库的 **Settings -> Secrets and variables -> Actions** 中配置以下可选签名密钥：

- `BUILD_CERTIFICATE_BASE64` 与 `P12_PASSWORD`：Base64 编码的 Apple 发布证书（`.p12`）及其导出密码
- `BUILD_PROVISION_PROFILE_BASE64`：包含主应用与 App Extensions（启用 `group.org.shion.shared` App Group 与 Push Notifications）的描述文件
- `KEYCHAIN_PASSWORD`：CI 临时钥匙串解锁密码
- `APP_STORE_CONNECT_API_KEY_ID`、`APP_STORE_CONNECT_ISSUER_ID`、`APP_STORE_CONNECT_API_KEY_BASE64`：用于自动上传 TestFlight 与提交 macOS 公证的 App Store Connect API 密钥

## 开源许可

本项目基于 [MIT License](LICENSE) 开源发布。
