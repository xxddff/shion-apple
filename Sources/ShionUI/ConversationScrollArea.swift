import SwiftUI
import ShionKit

private struct PauseAnswerFollowKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable () -> Void = {}
}

extension EnvironmentValues {
    var pauseAnswerFollow: @MainActor @Sendable () -> Void {
        get { self[PauseAnswerFollowKey.self] }
        set { self[PauseAnswerFollowKey.self] = newValue }
    }
}

/// Follow incoming tokens until the reader scrolls away. Expanding a source
/// after generation must leave the reader at the item they opened.
struct ConversationScrollArea<Content: View>: View {
    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var isSnapshot
    let turns: [ShionConversationTurn]
    let jump: String?
    let didJump: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var following = true
    @State private var interacting = false
    @State private var bottom = UUID()

    var body: some View {
        if isSnapshot {
            ShionScrollArea(content: content)
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    content().environment(\.pauseAnswerFollow, {
                        if turns.last?.isComplete == false { following = false }
                    })
                    Color.clear.frame(height: 1).id(bottom)
                }
                .onScrollPhaseChange { _, phase, context in
                    switch phase {
                    case .tracking, .interacting, .decelerating:
                        interacting = true
                    case .idle:
                        guard interacting else { return }
                        interacting = false
                        let geometry = context.geometry
                        following = geometry.contentSize.height - geometry.visibleRect.maxY < 48
                    default: break
                    }
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentSize.height
                } action: { _, _ in
                    if following, !interacting, turns.last?.isComplete == false {
                        reader.scrollTo(bottom, anchor: .bottom)
                    }
                }
                .onChange(of: turns.last?.turnId, initial: true) { _, last in
                    guard jump == nil, last != nil, turns.count > 1 || turns.last?.isComplete == false else { return }
                    following = true
                    reader.scrollTo(bottom, anchor: .bottom)
                }
                .onChange(of: jump, initial: true) { _, target in
                    guard let target else { return }
                    following = false
                    reader.scrollTo(target, anchor: .top)
                    didJump()
                }
                .overlay(alignment: .bottomTrailing) {
                    if !following {
                        Button {
                            following = true
                            reader.scrollTo(bottom, anchor: .bottom)
                        } label: {
                            Image(systemName: "arrow.down")
                                .padding(10).background(.regularMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(ShionL10n.string("threads.to_latest", language: lang))
                        .padding(12)
                    }
                }
            }
        }
    }
}
