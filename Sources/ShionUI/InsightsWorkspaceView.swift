import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// View 2 — Problems/Gaps, Research Ideas & Workflow Automation Suggestions (`InsightsWorkspaceView`).
public struct InsightsWorkspaceView: View {
    public let store: ShionStore
    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var isSnapshot
    @State private var selectedKindFilter: InsightItemKind?
    @State private var draftNote = ""

    public init(store: ShionStore) { self.store = store }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    private var filteredInsights: [InsightItem] {
        selectedKindFilter.map { kind in store.insights.filter { $0.kind == kind } } ?? store.insights
    }

    private var activeInsight: InsightItem? {
        store.selectedInsightId.flatMap { id in filteredInsights.first { $0.insightId == id } } ?? filteredInsights.first
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button { selectedKindFilter = nil } label: {
                        Text(ShionL10n.format("insights.filter.all", store.insights.count, language: lang))
                            .font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 5).shionGlassPill(isActive: selectedKindFilter == nil)
                    }.buttonStyle(.plain)
                    ForEach(InsightItemKind.allCases, id: \.self) { kind in
                        let c = store.insights.filter { $0.kind == kind }.count
                        Button { selectedKindFilter = kind } label: {
                            HStack(spacing: 5) {
                                Image(systemName: kind.symbolName).font(.caption2).foregroundStyle(kind.tintColor)
                                Text("\(kind.displayTitle(in: lang)) (\(c))").font(.caption.weight(.semibold))
                            }.padding(.horizontal, 10).padding(.vertical, 5).shionGlassPill(isActive: selectedKindFilter == kind)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 16).padding(.vertical, 10)
            }
            Divider()

            if filteredInsights.isEmpty {
                ContentUnavailableView(tr("insights.empty_title"), systemImage: "lightbulb.max", description: Text(tr("insights.empty_desc")))
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        ShionScrollArea {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(filteredInsights, id: \.insightId) { item in
                                    Button { store.selectedInsightId = item.insightId } label: { insightRow(item, isSelected: item.insightId == activeInsight?.insightId) }.buttonStyle(.plain)
                                }
                            }.padding(12)
                        }.frame(width: 310)
                        Divider()
                        if let insight = activeInsight { ShionScrollArea { insightDetailContent(insight).padding(20) } }
                    }
                    ShionScrollArea {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(filteredInsights, id: \.insightId) { item in
                                Button { store.selectedInsightId = item.insightId } label: { insightRow(item, isSelected: item.insightId == activeInsight?.insightId) }.buttonStyle(.plain)
                            }
                            if let insight = activeInsight { Divider(); insightDetailContent(insight) }
                        }.padding(16)
                    }
                }
            }
        }
        .navigationTitle(tr("workspace.section.insights"))
        .onChange(of: activeInsight?.insightId, initial: true) { _, _ in draftNote = activeInsight?.userNote ?? "" }
    }

    private func insightRow(_ item: InsightItem, isSelected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: item.kind.symbolName).font(.caption).foregroundStyle(isSelected ? .white : item.kind.tintColor)
                Text(item.kind.displayTitle(in: lang)).font(.caption2.weight(.bold)).foregroundStyle(isSelected ? .white.opacity(0.9) : item.kind.tintColor)
                Spacer()
                if item.pinned == true { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(isSelected ? .white : .orange) }
                Text(item.status.displayTitle(in: lang)).font(.caption2).foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary)
            }
            Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(isSelected ? .white : .primary).lineLimit(2)
            Text(item.summary).font(.caption).foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary).lineLimit(2)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.accentColor : ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10))
    }

    private func insightDetailContent(_ insight: InsightItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Label(insight.kind.displayTitle(in: lang), systemImage: insight.kind.symbolName).font(.caption.weight(.bold)).foregroundStyle(insight.kind.tintColor)
                        Label(insight.domain.displayTitle(in: lang), systemImage: insight.domain.symbolName).font(.caption).foregroundStyle(insight.domain.tintColor)
                    }
                    Text(insight.title).font(.title3.weight(.bold))
                }
                Spacer()
                Button {
                    Task { try? await store.updateInsight(InsightUpdatePayload(insightId: insight.insightId, operation: .setPinned, pinned: !(insight.pinned ?? false))) }
                } label: { Label(insight.pinned == true ? tr("insights.unpin") : tr("insights.pin"), systemImage: insight.pinned == true ? "pin.slash" : "pin") }
                .buttonStyle(.bordered).controlSize(.small)

                if isSnapshot {
                    Text(insight.status.displayTitle(in: lang)).font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 4).shionGlassPill()
                } else {
                    Menu(insight.status.displayTitle(in: lang)) {
                        ForEach(InsightUpdatePayloadStatus.allCases, id: \.self) { st in
                            Button(InsightItemStatus(rawValue: st.rawValue)?.displayTitle(in: lang) ?? st.rawValue) {
                                Task { try? await store.updateInsight(InsightUpdatePayload(insightId: insight.insightId, operation: .setStatus, status: st)) }
                            }
                        }
                    }.controlSize(.small)
                }
            }

            ObjectDiscussions(store: store, source: ContextSource(kind: .insight, sourceId: insight.insightId))
            Text(insight.summary).font(.body).foregroundStyle(.secondary)
            if let detail = insight.markdownDetail, !detail.isEmpty {
                ShionMarkdownView(detail).padding(14).frame(maxWidth: .infinity, alignment: .leading).shionCardChrome(cornerRadius: 12)
            }

            if let evidence = insight.evidence, !evidence.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("insights.citations_header")).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(evidence.enumerated()), id: \.offset) { _, cite in
                                Button { store.openCitation(cite) } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: cite.sourceType.symbolName).font(.caption2).foregroundStyle(Color.accentColor)
                                        Text(cite.label).font(.caption.weight(.semibold))
                                        if let p = cite.pageNumber { Text(ShionL10n.format("library.page_badge", p, language: lang)).font(.caption2.monospaced()).foregroundStyle(.secondary) }
                                        else if let r = cite.timestampRange { Text(r).font(.caption2.monospaced()).foregroundStyle(.secondary) }
                                        Image(systemName: "arrow.up.forward.square").font(.caption2).foregroundStyle(.secondary)
                                    }.padding(.horizontal, 10).padding(.vertical, 6).shionGlassPill(isActive: true)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            ForEach(insight.uiBlocks ?? [], id: \.blockId) { ShionUIBlockView(block: $0) }

            if let extName = insight.suggestedExtensionName {
                VStack(alignment: .leading, spacing: 6) {
                    Label(ShionL10n.format("insights.suggested_ext_header", extName, language: lang), systemImage: "puzzlepiece.extension.fill").font(.caption.weight(.bold)).foregroundStyle(.purple)
                    if let code = insight.suggestedExtensionCode, !code.isEmpty {
                        Text(code).font(.caption.monospaced()).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(ShionTheme.codeBlockBackground, in: RoundedRectangle(cornerRadius: 8))
                    }
                }.padding(12).shionCardChrome(cornerRadius: 12)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(tr("insights.note_header")).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ShionTextInput(tr("insights.note_placeholder"), text: $draftNote, vertical: true, lineRange: 2...4)
                    Button(tr("insights.save_note")) {
                        let n = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task { try? await store.updateInsight(InsightUpdatePayload(insightId: insight.insightId, operation: .updateNote, userNote: n)) }
                    }.buttonStyle(.bordered)
                }
            }

            HStack(spacing: 12) {
                Button { Task { do { try await store.updateInsight(InsightUpdatePayload(insightId: insight.insightId, operation: .promoteToThread)) } catch { store.recordClientError(error) } } } label: {
                    Label(tr("insights.promote_to_thread"), systemImage: "bubble.left.and.bubble.right.fill")
                }.buttonStyle(.borderedProminent)

                Button { Task { do { try await store.updateInsight(InsightUpdatePayload(insightId: insight.insightId, operation: .promoteToExtension)) } catch { store.recordClientError(error) } } } label: {
                    Label(tr("insights.promote_to_extension"), systemImage: "wand.and.stars")
                }.buttonStyle(.bordered)
            }
        }
    }
}
