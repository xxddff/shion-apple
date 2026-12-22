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

    @Environment(\.colorScheme) private var scheme
    @State private var search = ""
    public init(store: ShionStore, search: String = "") {
        self.store = store
        _search = State(initialValue: search)
    }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    private var filteredInsights: [InsightItem] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.insights.filter { item in
            (selectedKindFilter == nil || selectedKindFilter == item.kind) &&
            (term.isEmpty || item.title.localizedCaseInsensitiveContains(term) || item.summary.localizedCaseInsensitiveContains(term))
        }
    }

    private var activeInsight: InsightItem? {
        store.selectedInsightId.flatMap { id in filteredInsights.first { $0.insightId == id } } ?? filteredInsights.first
    }

    private var toolbar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                #if os(macOS)
                Text(tr("workspace.section.insights")).font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 0)
                #endif
                CollectionSearch(placeholder: tr("insights.search"), query: $search)
                    #if os(macOS)
                    .frame(maxWidth: 340)
                    #endif
            }.padding(.horizontal, 20).padding(.vertical, 12)
            CollectionFilters {
                CollectionFilter(title: tr("collection.all"), count: store.insights.isEmpty ? nil : store.insights.count,
                                 selected: selectedKindFilter == nil) { selectedKindFilter = nil }
                ForEach(InsightItemKind.allCases, id: \.self) { kind in
                    let count = store.insights.filter { $0.kind == kind }.count
                    CollectionFilter(title: kind.displayTitle(in: lang), symbol: kind.symbolName,
                                     count: store.insights.isEmpty ? nil : count,
                                     selected: selectedKindFilter == kind) { selectedKindFilter = kind }
                }
            }
        }
    }

    public var body: some View {
        CollectionPage {
            toolbar
        } results: {
            if filteredInsights.isEmpty {
                if store.insights.isEmpty {
                    CollectionPlaceholder(symbol: "lightbulb", title: tr("insights.empty_title"),
                        subtitle: tr("insights.empty_desc"), actionTitle: tr("library.open")) { store.focusLibrary() }
                } else {
                    CollectionPlaceholder(symbol: "magnifyingglass", title: tr("collection.noMatches"),
                        subtitle: tr("collection.narrowed"), actionTitle: tr("collection.clear")) {
                            selectedKindFilter = nil; search = ""
                        }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        ShionScrollArea {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(filteredInsights, id: \.insightId) { item in
                                    Button { store.selectedInsightId = item.insightId } label: { insightRow(item, isSelected: item.insightId == activeInsight?.insightId) }.buttonStyle(.plain)
                                }
                            }.padding(12)
                        }.frame(width: 275)
                        Divider()
                        if let insight = activeInsight { ShionScrollArea { insightDetailContent(insight).padding(20) }.frame(minWidth: 370) }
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
                Image(systemName: item.kind.symbolName).font(.caption).foregroundStyle(isSelected ? WorkspacePalette(scheme).ink : item.kind.tintColor)
                Text(item.kind.displayTitle(in: lang)).font(.caption2.weight(.bold)).foregroundStyle(isSelected ? WorkspacePalette(scheme).ink : item.kind.tintColor)
                Spacer()
                if item.pinned == true { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(Color.orange) }
                Text(item.status.displayTitle(in: lang)).font(.caption2).foregroundStyle(Color.secondary)
            }
            Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(isSelected ? WorkspacePalette(scheme).ink : Color.primary).lineLimit(2)
            Text(item.summary).font(.caption).foregroundStyle(Color.secondary).lineLimit(2)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? WorkspacePalette(scheme).mist : Color.clear, in: RoundedRectangle(cornerRadius: 10))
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

            if insight.status != .archived {
                Button { store.graphRoot = .insight(insight.insightId) } label: {
                    Label(tr("graph.title"), systemImage: "point.3.connected.trianglepath.dotted")
                }.buttonStyle(.plain).foregroundStyle(WorkspacePalette(scheme).ink)
                    .accessibilityIdentifier("shion.graph.insight")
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
