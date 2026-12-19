# Shion for Apple (`shion-apple`)

面向 **Shion Agent Protocol (`v1.0`)** 的 **Swift 6 + SwiftUI 全平台原生客户端**（支持 macOS 14+ 与 iOS / iPadOS 17+）。

本项目定位为轻量级、零 Electron 依赖的纯原生协议渲染器与系统级交互终端（常驻内存 `< 60 MB`），严格遵循 Swift 6 并发安全模型（`Sendable`、`actor`、`@MainActor @Observable`）：

- **macOS 原生桌面体验**：菜单栏状态驻留（`MenuBarExtra`）、`Option+Space` 全局快捷键呼出的毛玻璃无边框随手问浮窗（`NSPanel` + `NSVisualEffectView`），以及三栏式 `NavigationSplitView` 主工作区（**收件箱卡片与一键撤回**、**多分支会话与多模型并排对比**、**长周期盯梢与参考资料架**）。
- **iOS / iPadOS 全功能移动终端**：与桌面端共享核心 SwiftUI 视图层（紧凑屏幕自动适配三标签 `TabView`，iPadOS 保持三栏分屏），内置系统级分享扩展（**Share Extension**，支持语音录音、文档与链接的 `16 MB` 流式分片上传）与可交互远程推送通知扩展（**APNs Notification Service Extension** + `UNNotificationCategory`），借助 App Group 共享钥匙串（`group.org.shion.shared`）在锁屏后台直连 REST 接口完成卡片审批或静默操作撤回。
- **契约驱动强类型通信**：所有网络信封与业务状态模型均由权威契约 [`protocol/shion-protocol.schema.json`](protocol/shion-protocol.schema.json)（JSON Schema Draft 2020-12）零依赖自动生成为 `Codable, Sendable, Equatable` Swift 类型，支持基于单调递增游标（`last_event_cursor`）的 WebSocket 断线自动追帧回放。
- **原生多语言国际化（`zh-Hans` / `ja` / `en`）**：内置标准 `.lproj/Localizable.strings` 资源包（**简体中文 `zh-Hans`**、**日本語 `ja`**、**English `en`**），开箱自动识别 macOS / iOS 系统语言偏好（`跟随系统`），同时支持在连接设置页、顶部工具栏地球仪菜单及 macOS 菜单栏中**零重启实时切换界面语言**，并通过共享 App Group `UserDefaults` 同步至 Share Extension 与 Notification Service Extension。

---

## 下载与直接安装（无需本地编译）

macOS 用户（支持 **macOS 14.0 Sonoma 及更高版本**，原生兼容 **Apple Silicon M1/M2/M3/M4** 与 Intel 架构）无需安装 Xcode，可直接下载预编译好的原生安装包开箱使用：

1. **下载安装包**：前往 **[GitHub Releases](https://github.com/xxddff/shion-apple/releases)** 页面，下载最新版本的 **`ShionMac.dmg`**（推荐拖拽镜像包）或 **`ShionMac-macOS.zip`**（便携压缩包）。
2. **安装至应用程序目录**：双击打开 `ShionMac.dmg`，将窗口中的 **`ShionMac.app`** 拖拽至右侧 **`Applications`（应用程序）** 文件夹（若下载 `ShionMac-macOS.zip`，双击解压后将 `ShionMac.app` 拖入 `/Applications`）。
3. **清除 Gatekeeper 隔离标记（首次运行前执行一次）**：由于开源构建版本采用 Apple Silicon 兼容的 Ad-hoc 本地代码签名（未附加付费 Apple Developer ID 公证证书），首次直接双击可能会被 macOS Gatekeeper 拦截并提示“无法验证开发者”或“已损坏”。请打开系统「**终端（Terminal）**」执行一次以下命令即可放行：

   ```bash
   xattr -cr /Applications/ShionMac.app
   ```

4. **启动并连接服务端**：在「应用程序」或启动台中打开 **ShionMac**（应用将同时驻留于屏幕右上角菜单栏），在连接设置页填入服务端地址与访问凭据即可使用，并可随时通过 `Option + Space` 呼出随手问浮窗。
5. **（可选）SHA-256 完整性校验**：将同版本发布的 `SHA256SUMS.txt` 与安装包放在同一目录下，执行以下命令核验文件哈希：

   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```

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
│   ├── Entitlements/                     # 正式证书签名模板 (ShionMac / ShionIOS / Share & Notification Extensions)
│   ├── ShionMac/                         # macOS 主应用、菜单栏组件与 Option+Space 悬浮 NSPanel
│   ├── ShionIOS/                         # iOS / iPadOS 主应用与锁屏通知后台回调代理
│   ├── ShionShareExtension/              # iOS 系统分享面板扩展 (16 MB SHA-256 流式分片上传)
│   └── ShionNotificationExtension/       # iOS APNs 可交互通知服务扩展 (动态注入快捷审批按钮)
├── Tests/
│   ├── ShionProtocolTests/               # 协议编解码往返、状态机归约、传输层与钥匙串单元测试
│   └── ShionUITests/                     # 跨平台工作区视图逻辑、三语键位 100% 对齐校验与 @2x 多语言高分屏快照渲染测试
└── .github/workflows/ci.yml              # macos-15 契约校验、单元测试、快照导出、macOS Release 签名打包 (.dmg/.zip) 与自动发布 CI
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

### 2. 生成 Xcode 工程并执行本地应用编译与 Ad-hoc 签名

仓库通过 [`project.yml`](project.yml) 管理多平台应用与内嵌 App Extensions，默认支持在无付费签名证书环境下完成本地与 CI 编译及 Apple Silicon Ad-hoc 签名：

```bash
# 安装 XcodeGen（如尚未安装）并生成 ShionApple.xcodeproj
brew install xcodegen
xcodegen generate

# 编译 Release 版 macOS 原生应用 (ShionMac Universal Binary) 并执行 Apple Silicon 兼容 Ad-hoc 签名
xcodebuild \
  -project ShionApple.xcodeproj \
  -scheme ShionMac \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath ./build/shion-mac \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build
codesign --force --deep --sign - ./build/shion-mac/Build/Products/Release/ShionMac.app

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

### 3. 使用 Apple Developer 团队证书与 Entitlements 正式签名构建

为确保开源 CI 与无证书 Ad-hoc 签名构建不会因缺少描述文件（Provisioning Profile）触发 macOS / iOS `amfid` `SIGKILL`，[`project.yml`](project.yml) 默认不挂载受限 Entitlements。正式分发构建（启用 `group.org.shion.shared` App Group、共享钥匙串 `$(AppIdentifierPrefix)org.shion.shared` 与 APNs 推送权限）时，请传入 [`Apps/Entitlements/`](Apps/Entitlements/) 下对应的 `.entitlements` 模板（或在 Xcode Target -> **Signing & Capabilities** 中指定）：

```bash
xcodebuild \
  -project ShionApple.xcodeproj \
  -scheme ShionMac \
  -configuration Release \
  DEVELOPMENT_TEAM="<YOUR_TEAM_ID>" \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGN_IDENTITY="Developer ID Application" \
  CODE_SIGN_ENTITLEMENTS="Apps/Entitlements/ShionMac.entitlements" \
  build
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

---

## GitHub Actions CI、预编译发布包与可选公证配置

每一次 `push`、`pull_request` 以及 `v*` 版本标签推送均会在 GitHub Actions `macos-15` 环境中自动执行 [`.github/workflows/ci.yml`](.github/workflows/ci.yml)：

1. **契约同步与多语言单元测试门禁**：校验协议代码生成一致性与 `swift test --parallel`（单次并行编译并执行全部协议编解码、状态归约及 `en` / `zh-Hans` / `ja` 三语词条 100% 完整性校验；仅在常规代码变更或手动开启截图时导出 18 张 `@2x` 高分屏工作区快照）。
2. **macOS `Release` 构建、Ad-hoc 签名与极速发版通道（`v*` 标签）**：编译 `ShionMac.app`（`arm64` + `x86_64` 通用二进制），校验内嵌 `ShionApple_ShionKit.bundle` 三语资源包完整性，执行 `codesign --force --deep --sign -` 及严格签名验证（确保 Apple Silicon 设备零 `SIGKILL` 直接运行），自动打包 **`ShionMac.dmg`**（含 `/Applications` 拖拽软链接）、**`ShionMac-macOS.zip`**（基于 `ditto` 保留 Bundle 符号链接与元数据）及 **`SHA256SUMS.txt`**，上传为 `ShionMac-macOS-Release` 构建产物。推送 `v*` 版本标签时自动启用**极速发布流水线**（跳过无头 UI 快照渲染与 iOS 模拟器构建截图，且并发策略确保发版任务绝不被中途取消），直接通过 `softprops/action-gh-release@v2` 将 `ShionMac.dmg`、`ShionMac-macOS.zip` 与 `SHA256SUMS.txt` 发布至 GitHub Releases。
3. **按需 iOS 模拟器构建与实机三语截图验证**：在非 `v*` 发版且非纯文档变更的分支/PR 构建中（或通过 `workflow_dispatch` 的 `capture_screenshots` 参数按需控制），完成 `ShionIOS`（含内嵌 App Extensions）无签名构建，并启动 iPhone 16 Pro 模拟器分别抓取 `en`、`zh-Hans`、`ja` 实机运行截图（汇总共 21 张 PNG 上传为 `shion-ui-screenshots` 构建产物）。

若后续需要启用自动化 **iOS TestFlight 真机分发** 与 **macOS 公证版（Notarized Release）** 构建，可在 GitHub 仓库的 **Settings -> Secrets and variables -> Actions** 中配置以下可选签名密钥：

- `BUILD_CERTIFICATE_BASE64` 与 `P12_PASSWORD`：Base64 编码的 Apple 发布证书（`.p12`）及其导出密码
- `BUILD_PROVISION_PROFILE_BASE64`：包含主应用与 App Extensions（启用 `group.org.shion.shared` App Group 与 Push Notifications）的描述文件
- `KEYCHAIN_PASSWORD`：CI 临时钥匙串解锁密码
- `APP_STORE_CONNECT_API_KEY_ID`、`APP_STORE_CONNECT_ISSUER_ID`、`APP_STORE_CONNECT_API_KEY_BASE64`：用于自动上传 TestFlight 与提交 macOS 公证的 App Store Connect API 密钥

## 开源许可

本项目基于 [MIT License](LICENSE) 开源发布。
