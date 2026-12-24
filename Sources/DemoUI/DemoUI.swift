import AppKit
import SwiftUI

// 结构照着真应用来：系统侧栏、暖色纸面、工具栏、底部输入框、一个玻璃按钮。文字都是编的。

enum Paper {
    static let accent = Color(red: 0.66, green: 0.28, blue: 0.16)
    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.098, green: 0.090, blue: 0.082) : Color(red: 0.984, green: 0.969, blue: 0.941)
    }
}

/// 几条鲜艳的色带。放在玻璃底下，玻璃画没画出来一眼就能看出来。
private struct Bands: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array([Color.red, .orange, .yellow, .green, .blue, .purple].enumerated()), id: \.offset) { $0.element }
        }
    }
}

public struct DemoRoot: View {
    @Environment(\.colorScheme) private var scheme
    @State private var selection: String? = "reply"
    @State private var draft = "先谢谢山田，再说改了哪几处。"
    private let bands: Bool, rigidPage: Bool

    public init(bands: Bool = true, rigidPage: Bool = false) {
        self.bands = bands
        self.rigidPage = rigidPage
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("讨论") {
                    Label("给山田的回信", systemImage: "bubble.left").tag("reply")
                    Label("田中的审稿意见", systemImage: "bubble.left").tag("review")
                    Label("下周的安排", systemImage: "bubble.left").tag("plan")
                }
                Section("工作台") {
                    Label("洞见", systemImage: "lightbulb").tag("insight")
                    Label("通知", systemImage: "bell").tag("notice")
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 206, ideal: 228, max: 264)
        } detail: {
            page
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("新讨论", systemImage: "square.and.pencil") {}
                    }
                }
        }
        .tint(Paper.accent)
    }

    @ViewBuilder private var page: some View {
        if rigidPage { rigid } else { letter }
    }

    /// 照着真应用的空白页：不能滚动，两句话都硬要按内容给高度。单独试它会不会把侧栏顶出窗口。
    private var rigid: some View {
        VStack(spacing: 12) {
            Text("今天想一起梳理什么？").font(.system(size: 30)).fixedSize(horizontal: false, vertical: true)
            Text("把零散的线索、草稿或问题放在桌上，我们慢慢理清。").fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Paper.background(scheme))
    }

    private var letter: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(1..<9) { number in
                    Text("第 \(number) 处改动").font(.custom("Songti SC", size: 22).weight(.semibold))
                    Text("山田来信说，第二节的例子和结论对不上。田中建议把例子提前，先让读者看到问题，再讲做法。这一段照着改了，顺手删掉了重复的一句，图的编号也跟着往后挪了一位。")
                        .font(.system(size: 15))
                        .lineSpacing(7)
                    if bands { Bands().frame(height: 14) }
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .background(Paper.background(scheme))
        .overlay(alignment: .bottomTrailing) { jump }
        .safeAreaBar(edge: .bottom) { composer }
    }

    private var jump: some View {
        Button {} label: {
            Label("回到最新", systemImage: "arrow.down").padding(.horizontal, 16).padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .background { if bands { Bands().frame(width: 190, height: 18) } }
        .padding(28)
    }

    private var composer: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus").foregroundStyle(.secondary)
            TextField("写下想法…", text: $draft).textFieldStyle(.plain)
            Image(systemName: "arrow.up.circle.fill").font(.system(size: 24)).foregroundStyle(Paper.accent)
        }
        .font(.system(size: 15))
        .padding(.horizontal, 18)
        .frame(maxWidth: 640, minHeight: 52)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}

/// 无边框的小面板，底是玻璃，窗口本身透明。
@MainActor
public func makeDemoPanel() -> NSPanel {
    let size = NSSize(width: 420, height: 52)
    let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.contentView = NSHostingView(rootView: HStack(spacing: 12) {
        Image(systemName: "sparkles").foregroundStyle(Paper.accent)
        Text("随手问一句：田中的稿子看到哪儿了？")
        Spacer(minLength: 0)
        Image(systemName: "arrow.up.circle.fill").foregroundStyle(Paper.accent)
    }
    .font(.system(size: 15))
    .padding(.horizontal, 18)
    .frame(width: size.width, height: size.height)
    .glassEffect(.regular, in: .capsule))
    return panel
}
