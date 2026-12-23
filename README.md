# Shion for Apple

> **`reborn` 分支进度说明（PR #0 基建阶段）**：当前 `reborn` 分支构建独立的 **`ShionReborn.app`**（Bundle ID `org.shion.reborn.mac`，使用自身 `UserDefaults.standard`，可与正在使用的旧版 `ShionMac.app` 并存安装而互不覆盖）。本阶段仅包含双包工程骨架（跨平台零 UI 依赖的 `Core/` 与 macOS 界面层 `Sources/ShionUI/`）、可启动的温润纸感空窗与 `⌥Space` 随手问浮窗，以及双端 CI 验证。真实的一次性配对码传输、模型目录读取与 `Protocol v1` 会话快照同步将在后续 `M1` / `M2` PR 中接入；下文提及设备令牌与旧版路由的段落仍对应 `main` 分支旧版说明，随 `reborn` 实装逐步替换。

使用 Swift 6.4 开发的原生客户端，支持搭载 Apple Silicon 的 Mac、iPhone 和 iPad，要求 macOS、iOS 或 iPadOS 26.0 及以上。三端共享 [协议模型](Sources/ShionProtocol/GeneratedProtocol.swift)、[会话状态](Sources/ShionKit/ShionStore.swift) 和 [界面](Sources/ShionUI)。简体中文、日本語和英语由 [String Catalog](Sources/ShionKit/Resources/Localizable.xcstrings) 维护。

## 在 Mac 上使用

1. 打开对应提交的 [GitHub Actions 构建](https://github.com/xxddff/shion-apple/actions/workflows/ci.yml)，下载 `ShionMac-macOS-Release`。解压外层产物，进入含有 DMG、ZIP 和 `SHA256SUMS.txt` 的文件夹，运行 `shasum -a 256 -c SHA256SUMS.txt`。
2. 打开 `ShionMac.dmg`，将 `ShionMac.app` 拖到「应用程序」。也可用 Finder 解压 `ShionMac-macOS.zip` 安装同一份 App。
3. Mac 安装包仅包含 Apple Silicon（`arm64`）代码，采用 Ad Hoc 本机签名，未经 Apple 公证。若 macOS 提示开发者无法验证，请先核对来源和完整性，再参考 [Apple 的单应用打开说明](https://support.apple.com/zh-cn/102445)。遇到文件损坏或校验失败时重新下载。
4. 第一次启动会打开连接设置。填写你的 Shion HTTPS 地址和设备令牌。如果服务器使用 [Cloudflare Access 服务令牌](https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/)，同时填写 Client ID 和 Client Secret。通过授权 SSH 隧道连接时，地址可用 `http://127.0.0.1:8787`。
5. 点「保存并连接」。Shion 会先读取启动信息，再校验 WebSocket 欢迎消息。两步都成功后才替换原连接。Mac 的凭据存储在登录钥匙串。更换签名或更新应用后，系统可能再次请求钥匙串访问。

模型授权在 Shion 服务端处理。请勿在客户端的设备令牌栏填写模型 API 密钥、浏览器登录码或 OAuth 凭据。

## 对话与上下文

- 网关关闭自动归属后，主窗和随手问的追问直接发到当前分支，不再等待归属判断或历史加载。没有当前讨论的随手问会新建讨论，保留普通记忆召回。需要隔离时选择「单独提问」。网关开启自动归属或未提供开关时，客户端仍会先查询归属。
- 主窗口默认打开讨论。点击资料中的关联讨论，或回答旁的并排阅读按钮，进入同一窗口的阅读视图。收起资料保留同一讨论、分支、模型和草稿。Mac 使用 AppKit 的窗口、原生文本编辑器和 PDFKit。
- 按 Option + Space 呼出随手问。可以直接输入，主动选择讨论，或独立新建。归属有歧义时，确认前不会把消息写入候选讨论。展开到主窗口不自动置顶，关闭浮窗不归档。未发完的内容保留在内存中。
- 同一条回答中可以交替出现正文、时间轴、比较表、键值和指标。组件按模型给出的顺序逐个显示。生成中可预览，完成后可以针对任一组件追问。重新打开讨论或切换分支时保留原来的顺序。多模型对比的各列独立排版。需要联动时可使用下文的交互回答。
- 时间轴和比较表可以切换、点选、追问。点选只改变预览和相关追问的指代。「记为结论」保存本分支的决定。可在讨论菜单里修改或清除。选择「改归属」会把最后一问移至目标草稿，确认后再发。已有外部操作和服务器原始日志不会撤销。
- 在工作区切换模型时沿用当前讨论和分支。新话题可以独立展开，再从插问返回。草稿和待发附件留在原分支，未发送的草稿只保存在本次进程中。
- 在撰写区打开「管理上下文」。选择下一轮的资料，引用其他讨论的摘要或特定消息。固定会影响后续生成，关联用于查找讨论，屏蔽约束当前分支的后续读取。
- 展开每轮下方的上下文，查看来源、引用理由、读取范围、期限、模型和用量。可以查看当前版本，原资料变化时会提示。单轮引用结束后，Shion 不再重发临时材料。模型已经写进回答的文字仍属于对话历史。
- 在记忆管理中维护正式决定、带起止日期的例外和待确认提议。可以修正外部记忆、查看历史、按来源返回讨论或删除本地条目。屏蔽限制 Shion 再次读取，不代表外部服务已清除原数据。
- [对象关系网实验](OBJECT_GRAPH.md)可以从一份资料、一个洞察或讨论分支出发，查看关联、来源、分支结论和回答。试连只保留到关闭关系网。
- 不采集电脑活动历史。资料库文件和主动引用的内容由你选择。

## 交互回答

试着问「东馆 40 座，西馆 60 座，预计 55 人，人数在 20 到 70 之间。用滑杆试算余座和多印 3 份的讲义数，能切换表格和柱状图。」配套网关允许模型在合适时自动插入交互区。要主动指定格式，在主窗口或随手问的 **更多操作（…）** 里选择 **交互回答**。选项只作用于下一条问题，点输入框上方的小标签可以取消。

**离线体验**可以在 Xcode 的 Edit Scheme → Run → Arguments 中勾选 `--shion-openui-preview`，如需简体中文，另加 `--shion-lang zh-Hans`，或在 Mac 运行下面的命令。预览使用内存中的示例会话，发送键禁用。退出后去掉启动参数即可正常使用。

```bash
open -n "/Applications/ShionMac.app" --args --shion-openui-preview --shion-lang zh-Hans
```

- 把人数从 55 调到 63，讲义从 58 份变为 66 份，两间教室分别缺 23 和 3 个座位。切换表格和柱状图共用同一人数。点击「按这个人数追问」会把问题追加到草稿，正式会话中仍需按发送。
- 每个完整区块收到后即能操作，后面的正文可以继续生成。试算只保存在本次进程的内存里，保留最近编辑的 48 个区块，按分支、模型和区块区分。退出后按回答的初始值重建。
- [原生渲染层](Sources/ShionUI/InteractiveReplyView.swift) 使用 OpenUI 1.3.1。界面没有注册联网查询或写入工具。网页链接需点击，固定的 HTTPS 图片由设备直接加载，无需再点一次。没有图片来源审查或服务器图片代理。Mac 测试包沿用现有签名配置，未启用 App Sandbox。图片站点可以看到访问时间、出口 IP 和请求网址，重新打开讨论可能再次加载。
- 网关通过 `answer_parts[].openui` 附带有版本的展示数据，`text` 保留初始值的文字答案。不支持的版本、无效内容和中断的原生区块显示文字。旧版 2.0 网关只能在主动选择格式时尝试使用 `shion-ui` 代码围栏，效果取决于模型是否按格式生成，原文会保留在该网关的对话历史。普通代码示例不自动启用。

## 客户端与网关

本版要求配套的网关。WebSocket 使用 `/api/v1/ws` 和 `2.0` 消息版本。HTTP 和 WebSocket 都只读取 `model_catalog`。模型 ID 是 `auto` 或目录中的完整 `pi/<provider>/<model>`，客户端按 `reply_to` 匹配本机发出的请求。新建讨论遇到不匹配的版本会失败，更新客户端和网关后再连接。富内容的 `answer_parts` 按顺序内含文字或完整原生组件。

## 模型与思考强度

点击主窗输入区的模型名，或在随手问的「…」中打开模型选择器。搜索会匹配模型名称、提供方和模型标识。模型按连接来源分组，Antigravity ACP 的 Claude 与 Claude Code 分开列出。可以在当前模型上方选择它支持的思考强度，点击「完成」后发送。切换模型保留同一讨论。多模型对比时可以为各列分别设置档位。

打开选择器时从网关读取目录，右上角可强制刷新。输入「反重力 Claude」可以只看 Antigravity 的 Claude。所选模型或档位下架后，草稿会保留，并提示重新选择。能否调用取决于当前登录的权限、额度及提供方状态。未公布思考档位的模型会隐藏调节操作。

## 听写与语音备忘

- 主窗口和随手问的麦克风都使用 Apple Speech 的 [DictationTranscriber](https://developer.apple.com/documentation/speech/dictationtranscriber) 进行设备端听写。首次使用需授权麦克风，系统可能下载语言资源。可以在输入框的更多操作里切换中文、日语或英语。设备或语言不支持时保留人工输入，不会回退到音频上传。
- 停止听写后检查文字，按发送才会进入话题判断和模型。普通听写不创建录音文件、上传音频或自动发送。文字和主动选中的附件仍然按普通提问处理。关闭 Mac 浮窗会停止采集。
- 「语音备忘」在更多操作或资料库中单独打开。停止后可丢弃，确认上传才进入资料库。长录音可从资料库直接导入。上传后的音频可由服务器配置的云端服务处理。
- 上传失败可在窗口里重试。Mac 上还可以点击「在访达中显示录音」，先将临时录音复制到自己的文件夹。关闭窗口前请保留需要的副本。
- TUS 分块上传使用每次传输独立的临时目录。资料预览保存在应用自己的缓存目录。两者都不要求 App Group 写入权限。

## 直接打开交付的 Xcode 工程

下载 `ShionApple-Xcode` 构建产物并校验其中的 ZIP。解压后进入 `ShionApple`，打开 `ShionApple.xcodeproj`。工程与 `Package.swift`、`Sources`、`Apps`、`Tests` 和 `protocol` 必须保持相对位置。首次打开需要联网解析 Swift Package 依赖。`BUILD_COMMIT.txt` 记录了对应的客户端提交。

| Scheme | 本地用途 |
|---|---|
| `ShionMac` | 在 Apple Silicon Mac 上运行主窗口、菜单栏和随手问浮窗 |
| `ShionIOS` | 选择 iPhone 或 iPad 模拟器，运行主应用与分享、通知扩展，按 Command + U 跑界面测试 |

应用图标在 [Apps/Shared/Shion.icon](Apps/Shared/Shion.icon)，可用 Icon Composer 替换。界面预览启动参数为 `--shion-demo-preview --shion-lang zh-Hans`，也可以选择 `ja` 或 `en`。预览使用内存中的示例数据，不读取设备凭证或本机扩展选择。要连接真实服务请移除预览参数。

### 后续真机签名

工程默认保持无团队配置。CI 在模拟器上对测试运行器使用本机签名。要连接个人设备，请在 Xcode 中完成以下设置。

1. 选择开发团队，为 `ShionIOS`、`ShionShareExtension` 和 `ShionNotificationExtension` 设置可用的 Bundle ID，扩展 ID 应从主应用 ID 派生。
2. 在项目和对应目标的 Build Settings 中启用签名，检查 `CODE_SIGNING_ALLOWED`、`CODE_SIGNING_REQUIRED` 和 `CODE_SIGN_IDENTITY`。使用自动签名时选择 Apple Development。不要把一个目标的签名文件强制覆盖到整个工程。
3. 按需从 [Apps/Entitlements](Apps/Entitlements) 为每个目标选择对应模板，配置 App Groups 和 Keychain Sharing。若更换组名，同时修改 [ShionEndpointConfig](Sources/ShionKit/ShionClientConfig.swift) 中的默认值。
4. 真机推送还需在开发者账户中配置 Push Notifications，并让 APNs 环境和服务端应用标识与签名配置一致。设备签名、真机推送和 App Store 分发不属于模拟器测试的覆盖范围。

## 从 Git 构建

安装 Xcode 27 和对应的模拟器运行时。CI 采用 Xcode 27.2。首次构建需要信任来自 `thesysdev/openui` 的 `OpenUIMacros`，请核对 [1.3.1 的锁定提交](https://github.com/thesysdev/openui/tree/57f519eccbf6d7e681901df889056d7d3e02a544)。源码检出后通过 [XcodeGen 配置](project.yml) 生成共享工程。

```bash
python3 scripts/codegen_swift.py --check
swift test --parallel
brew install xcodegen
xcodegen generate
open ShionApple.xcodeproj
```

[共享协议](protocol/shion-protocol.schema.json) 修改后，运行 `python3 scripts/codegen_swift.py` 并同步服务端。用 `swift test --filter ConversationWireTests` 回放 Pi 服务端生成的合成会话。要导出三语静态快照，设置 `SHION_RENDER_SNAPSHOTS_DIR` 后运行 `swift test`。

`ShionMac` 仅编译 `arm64`。[构建脚本](scripts/mac_archs.sh) 在签名前处理嵌入 App 的预编译框架和辅助程序，保持 Swift Package 缓存不变。CI 会逐一检查挂载的 DMG 和解压的 ZIP 中的 Mach-O 架构。

## 在 GitHub Actions 按需运行

打开 [Build & Verify Shion Apple](https://github.com/xxddff/shion-apple/actions/workflows/ci.yml)，选择 `feat/openui-native` 分支。**留空只打 Mac 安装包。** 选中多项会在同一次运行中组合执行。只选测试不会生成 Mac 安装包。选择 `full` 跑完整回归，截图和真机归档仍需单独勾选。

| 需要的结果 | 手动参数 | 产物或验证 |
|---|---|---|
| Apple Silicon 安装包 | `mac=true` | `ShionMac-macOS-Release`，包含签名、架构、资源和启动检查 |
| Swift 包的全部测试 | `swift=true` | 在任务摘要中显示测试数 |
| 一个测试类或方法 | `swift_filter=UploadStorageTests` 或 `swift_filter=ConversationWireTests/testServerConversationExchange` | 自动选择 Swift，也接受单独的方法名 |
| Mac 窗口与截图 | `capture_screenshots=true` | 单选时仅跑窗口、随手问与渲染测试，产物为 `shion-mac-window-checks` |
| iOS 模拟器 App | `ios_build=true` | `ShionIOS-Simulator`，不启动设备，不能安装到真机 |
| 单台设备的界面测试 | `iphone=true` 或 `ipad=true` | `ShionApple-iPhone-Tests` 或 `ShionApple-iPad-Tests`，含 xcresult 和摘要 |
| 某个界面操作 | `ui_test=testProviderModelAndThinkingSelection` | 填[方法名](Tests/AppleUITests/ShionIOSUITests.swift)，默认在 iPhone 跑，勾选 iPad 即只跑 iPad |
| 可移植源码工程 | `xcode=true` | `ShionApple-Xcode`，含依赖锁定和共享 Scheme |
| 协议生成校验 | `protocol=true` | 在 Linux 比对生成文件 |
| 完整回归 | `full=true` | 协议、Swift、Mac 包、Xcode 工程和两台模拟器，不与单项筛选组合 |

选中两台设备会复用一次 `build-for-testing`，各自并行运行 `test-without-building`，共享的模拟器测试文件保留 1 天。单台设备在同一台 Mac 上完成编译和测试。`capture_screenshots` 给已选的界面测试附加截图。仅勾选 Mac 包和截图时会额外运行 Mac 快照测试。只缓存依赖下载。已生成的 App、签名和测试结果均来自本次构建。

网页若仍显示旧分支的参数，可在本仓库使用 [GitHub CLI](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow) 指定分支。以下命令各自独立，按需选一条。

```bash
gh workflow run ci.yml --ref feat/openui-native -f mac=true
gh workflow run ci.yml --ref feat/openui-native -f swift_filter=UploadStorageTests
gh workflow run ci.yml --ref feat/openui-native -f iphone=true -f ipad=true -f ui_test=testInteractiveReplyChangesLocallyAndOnlyDraftsFollowUp -f capture_screenshots=true
gh workflow run ci.yml --ref feat/openui-native -f mac=true -f xcode=true
```

向 `main` 推送或向它提交 PR 时，[选择规则](scripts/ci_plan.py)按改动范围决定任务。纯文档改动只使用 Linux。Mac 专属改动跳过手机和平板，共享代码、依赖、工程或未知改动保留完整回归。手动任务互不取消。仅推送 `v*` 标签时，协议检查、Swift 测试和 Mac 打包都通过后才能公开发布。

### 可选的 iOS 真机归档

手动选择 `archive_ios=true` 可在同一次运行中导出匹配的 Xcode 工程与真机归档。若还需要 Mac 包，同时选 `mac=true`。该选项默认关闭，普通推送、PR 和单独的 `full` 均不会生成真机归档。公开产物 `ShionIOS-Device-Archive` 保留 1 天，包含 Release 配置的真机 `.xcarchive` 压缩包和 SHA-256 校验值。主应用、分享扩展和通知扩展均带有源码提交标记。归档没有分发签名和描述文件，需要在受信任的环境中签名后才能分发。无需向此仓库提供 Apple 凭据。

本项目基于 [MIT License](LICENSE) 开源。
