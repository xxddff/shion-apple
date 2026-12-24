# Shion for Mac

Shion 是放在自己服务器上的 AI 助手：模型用自己的 API，对话和文件都存在自己那里。这是她在 Mac 上的 App。

`reborn` 分支是重写的新版 **Shion Reborn**，能和旧的 `ShionMac.app` 同时装着，互不影响。旧版在 [`main`](https://github.com/xxddff/shion-apple/tree/main)。

## 现在能做什么

- 在多段讨论里提问，看着她一段段答。可以中途停下、插一句话，没答成的再答一次。
- 带着文件或图片提问，也能一键拍下单个窗口、带上正在看的网页或剪贴板内容，或在别的 App 里选中文字点“服务 > 问 Shion”。
- 在别的 App 里按 `⌥Space` 随手问，不抢前面的窗口。过了半天的收进“较早的随手问”。
- 换模型、换思考强度，同一段讨论接着聊。
- 她查资料时，看得见在查什么、查没查成。
- 断线了自己重连。写了一半的字、还没送到的话，退出重开都还在。
- 界面有简体中文、日本語、English。

录音和听写还在做。

## 安装

要一台 Apple 芯片、macOS 26 以上的 Mac，和一台跑着 Shion Reborn 服务端的机器。

1. 登录 GitHub，打开 [`reborn` 的构建](https://github.com/xxddff/shion-apple/actions/workflows/ci.yml?query=branch%3Areborn+is%3Asuccess)，从上往下找最近一次页面底部有 `ShionReborn-macOS-Release` 的，下载它。只改了测试的那几次没有安装包。
2. 打开“终端”，运行这一条。它从“下载”里找到刚下的那份，退掉旧版、换上新版、打开：

   ```sh
   curl -fsSL https://raw.githubusercontent.com/xxddff/shion-apple/reborn/scripts/install_mac.sh | bash
   ```

   这台 Mac 上有 Apple 开发者证书的，它会用证书在本机重签一遍，以后换版系统应该就不再问钥匙串密码。证书不离开这台 Mac。

**不想用终端的**：解压，打开 `ShionReborn.dmg`，把 App 拖进“应用程序”。换新版时先按 `⌘Q` 退出旧的，只关窗口它还在菜单栏里开着。安装包没有经过 Apple 公证，这样装的，每一版第一次打开都要走四步：

1. 打开 App，弹出“未打开”，点“完成”。别点“移到废纸篓”，那会把 App 删掉。
2. 到“系统设置 > 隐私与安全性”，翻到最下面，点“仍要打开”。
3. 再弹一次，还是点“仍要打开”。
4. 输入这台 Mac 的管理员密码。

想先核对有没有下坏，在解压出来的文件夹里运行 `shasum -a 256 -c SHA256SUMS.txt`。

## 连上服务端

1. 在服务器上生成配对码。它 10 分钟内有效，只能用一次。
2. 在 App 左下角点“未配对”，填地址和配对码，点“连接并配对”。配好就能问；用哪个模型在输入框右下角换，没选过的用服务端列的第一个。

| 怎么连 | 地址填什么 |
|---|---|
| 服务端有 HTTPS 网址 | `https://shion.example.com` |
| 用 SSH 转到这台 Mac：`ssh -L 8790:127.0.0.1:8790 你的服务器` | `127.0.0.1:8790` |

服务端前面有 Cloudflare Access 的，在“前置代理请求头”里填服务令牌的 ID 和密钥。模型的 API 密钥只放在服务器上，App 里不用填，也别填。

配对的凭据存在登录钥匙串。换了一版安装包，系统会再问一次能不能读，选“始终允许”。草稿和没送到的话在 `~/Library/Application Support/org.shion.reborn.mac`。

## 开发

| 目录 | 里面是什么 |
|---|---|
| `Core/` | 协议类型，和连接、讨论、草稿、传文件这些状态。不碰界面，Linux 上也能编、能测 |
| `Sources/ShionMacSystem/` | 用到的 Mac 系统接口，没有画面 |
| `Sources/ShionUI/` | 界面 |
| `Apps/ShionMac/` | App 本身 |
| `protocol/` | 和服务端共用的协议和样例，从哪来写在 [SOURCE.md](protocol/SOURCE.md) |

```sh
swift test --package-path Core     # 核心，Linux 也行
swift test                         # 全部，要 Mac 和 Xcode 27
brew install xcodegen && xcodegen generate && open ShionApple.xcodeproj
python3 scripts/codegen_swift.py   # 换了协议，重新生成类型
```

`Core` 可以直接和真的服务端对跑，模型换成离线替身，中途会随机断线、杀掉服务端。要 Node 24，服务端目录里先装好依赖：

```sh
SHION_SERVER=服务端目录 swift test --package-path Core --filter LiveTests
```

不连服务端也能看界面：给 App 加启动参数 `--shion-sample protocol/fixtures/07-search-handoff.jsonl`，就照这份样例画出来。

[MIT License](LICENSE)
