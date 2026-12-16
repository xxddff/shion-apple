# Shion for Apple (`shion-apple`)

Native **Swift 6 + SwiftUI Multiplatform** client (macOS & iOS/iPadOS) for the **Shion Agent Protocol (`v1.0`)**.

Designed as a lightweight, zero-Electron protocol renderer (`< 60 MB` resident memory) featuring:
- **macOS**: MenuBar presence indicator, `NSPanel` global-hotkey quick-ask floating panel, and a 3-column `NavigationSplitView` workspace (`Cards & Undo`, `Threads & Branching`, `Long-Horizon Watches & Reference Shelf`).
- **iOS / iPadOS**: Shared SwiftUI views, system **Share Extension** (audio, links, documents), and **APNs Actionable Notifications** (`UNNotificationCategory`) with background HTTP resolution via App Group Keychain credentials.
- **Schema-Driven Wire Contract**: Strongly-typed Swift `Codable & Sendable` models generated directly from [`protocol/shion-protocol.schema.json`](protocol/shion-protocol.schema.json).

## Repository Layout

```text
shion-apple/
├── protocol/shion-protocol.schema.json   # Authoritative wire protocol JSON Schema (Draft 2020-12)
├── scripts/codegen_swift.py              # Zero-dependency Swift 6 Codable generator
├── Package.swift                         # Swift Package (ShionProtocol + ShionKit)
├── Sources/
│   ├── ShionProtocol/                    # Auto-generated Codable/Sendable wire models
│   └── ShionKit/                         # Transport, Keychain & state management core
├── Tests/
│   └── ShionProtocolTests/               # Wire serialization & round-trip unit tests
└── Apps/                                 # Xcode multiplatform app & extension targets
```

## Protocol Code Generation

```bash
python3 scripts/codegen_swift.py
```

## GitHub Actions CI & Signing Secrets

A ready-to-use GitHub Actions workflow template is provided at [`ci/github-actions-ci.yml`](ci/github-actions-ci.yml) (move to `.github/workflows/ci.yml` with a `workflow`-scoped token to activate automatic `macos-15` verification and `swift test`).
For automated **iOS TestFlight** uploads and **macOS Notarized Release** builds, configure the following repository secrets:

- `BUILD_CERTIFICATE_BASE64` & `P12_PASSWORD`
- `BUILD_PROVISION_PROFILE_BASE64`
- `KEYCHAIN_PASSWORD`
- `APP_STORE_CONNECT_API_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`, `APP_STORE_CONNECT_API_KEY_BASE64`
