import Foundation
import SwiftUI
import ShionKit
import ShionProtocol

struct AnswerOption: Identifiable {
    let id: String
    let name: String
    let value: String
    let detail: String
    let fields: [String]
    var label: String { [value, name].filter { !$0.isEmpty }.joined(separator: " · ") }

    static func choices(_ block: ShionUIBlock) -> [AnswerOption] {
        switch block.kind {
        case .timeline:
            return (block.timelineItems ?? []).map { item in
                let caption = [item.title, item.durationLabel].compactMap { $0 }.joined(separator: " · ")
                return AnswerOption(id: item.itemId, name: caption, value: item.timestampLabel,
                                    detail: item.subtitle ?? "", fields: [item.timestampLabel, caption, item.subtitle ?? ""])
            }
        case .dataTable:
            let columns = block.dataTable?.columns ?? []
            return (block.dataTable?.rows ?? []).enumerated().map { index, fields in
                let labels = Array(fields.prefix(2))
                let detail = zip(columns, fields).map { $0 + "  " + $1 }.joined(separator: "   ·   ")
                return AnswerOption(id: String(index), name: labels.dropFirst().first ?? "", value: labels.first ?? "",
                                    detail: detail, fields: fields)
            }
        default: return []
        }
    }
}

struct InteractiveAnswer: View {
    let store: ShionStore
    let thread: ThreadSummary
    let turn: ShionConversationTurn
    let block: ShionUIBlock
    let entry: String
    let quick: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.shionLanguage) private var lang
    @Environment(\.pauseAnswerFollow) private var pauseFollow
    @State private var showTable = false
    @State private var localDecision: String?
    private var p: WorkspacePalette { WorkspacePalette(scheme) }
    private var options: [AnswerOption] { AnswerOption.choices(block) }
    private var active: AnswerOption? {
        let marker = store.composerDraft(for: thread).preview ?? thread.activeBranch?.selection
        guard let marker, marker.entryId == entry, marker.blockId == block.blockId else { return nil }
        return options.first(where: { $0.id == marker.itemId })
    }
    private var decided: Bool {
        guard let active else { return false }
        let value = [block.title, active.label].compactMap { $0 }.joined(separator: " · ")
        return (thread.activeBranch?.decision ?? localDecision) == value
    }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 10) {
                Text(block.title ?? tr("desk.details")).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if block.kind == .timeline {
                    HStack(spacing: 2) {
                        segment(false, "desk.time"); segment(true, "desk.table")
                    }.padding(2).background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                }
            }
            if block.kind == .timeline && !showTable {
                if options.count <= 3 {
                    ViewThatFits(in: .horizontal) {
                        timeline
                        verticalList
                    }
                } else { verticalList }
            } else { comparison }
            if let active {
                Divider()
                if !active.detail.isEmpty && block.kind == .timeline {
                    Text(active.detail).font(.system(size: 14)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 17) {
                    Button { follow(active) } label: { Label(tr("desk.follow"), systemImage: "arrow.up.right") }
                        .accessibilityIdentifier("shion.answer.ask")
                    Button { pick(active, confirm: true) } label: {
                        Label(tr(decided ? "desk.resolved" : thread.activeBranch?.decision == nil ? "desk.decision" : "desk.updateDecision"),
                              systemImage: decided ? "checkmark" : "bookmark")
                    }.disabled(decided).accessibilityIdentifier("shion.answer.decide")
                }
                .font(.system(size: 13, weight: .medium)).foregroundStyle(p.ink).buttonStyle(.plain)
                .padding(.vertical, 3).disabled(entry.isEmpty)
            } else if block.kind == .timeline && !showTable && options.contains(where: { !$0.detail.isEmpty }) {
                Text(tr("desk.datePreview")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onChange(of: entry, initial: true) { _, value in
            // Only the most recently previewed block owns the pending choice.
            guard !value.isEmpty, let preview = store.composerDraft(for: thread).preview,
                  preview.entryId.isEmpty, preview.blockId == block.blockId,
                  let item = options.first(where: { $0.id == preview.itemId }) else { return }
            pick(item)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [p.sidebar, p.tint], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 16))
    }

    private func segment(_ table: Bool, _ title: String) -> some View {
        Button {
            if entry.isEmpty { pauseFollow() }
            showTable = table
        } label: {
            Text(tr(title)).font(.system(size: 12, weight: table == showTable ? .semibold : .regular))
                .lineLimit(1).padding(.horizontal, 10).frame(minHeight: 27)
                .background(table == showTable ? p.field : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).fixedSize()
        .accessibilityAddTraits(table == showTable ? .isSelected : [])
        .accessibilityIdentifier(table ? "shion.answer.table" : "shion.answer.timeline")
    }

    private var timeline: some View {
        HStack(spacing: 0) {
            if let anchor = block.anchorTime {
                stop(name: block.anchorLabel ?? "", value: anchor, isFirst: true, isLast: false, marked: false, option: nil)
            }
            ForEach(options) { item in
                stop(name: item.name, value: item.value, isFirst: block.anchorTime == nil && item.id == options.first?.id,
                     isLast: item.id == options.last?.id, marked: item.id == active?.id, option: item)
            }
        }
    }

    private func stop(name: String, value: String, isFirst: Bool, isLast: Bool, marked: Bool, option: AnswerOption?) -> some View {
        let alignment: HorizontalAlignment = isFirst ? .leading : isLast ? .trailing : .center
        let dot = marked ? p.accent : option == nil ? Color.secondary : p.field
        return Button {
            if let option { pick(option) }
        } label: {
            VStack(alignment: alignment, spacing: 6) {
                Text(name).font(.system(size: 12, weight: marked ? .semibold : .regular))
                    .foregroundStyle(marked ? p.ink : Color.secondary).fixedSize()
                HStack(spacing: 0) {
                    Rectangle().fill(p.ink.opacity(isFirst ? 0 : 0.30)).frame(width: isFirst ? 5 : nil, height: 1)
                    Circle().fill(dot)
                        .overlay(Circle().stroke(marked ? p.ink.opacity(0.2) : p.ink.opacity(0.55), lineWidth: marked ? 5 : 1))
                        .frame(width: 8, height: 8)
                    Rectangle().fill(p.ink.opacity(isLast ? 0 : 0.30)).frame(width: isLast ? 5 : nil, height: 1)
                }
                Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(marked ? p.ink : Color.primary).fixedSize()
            }.padding(.vertical, 3).frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(option == nil)
        .accessibilityAddTraits(marked ? .isSelected : [])
        .accessibilityIdentifier("shion.answer.option." + (option?.id ?? "anchor"))
    }

    private var verticalList: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let time = block.anchorTime {
                Text([time, block.anchorLabel ?? ""].joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(options) { item in
                let marked = item.id == active?.id
                Button { pick(item) } label: {
                    HStack {
                        indicator(marked)
                        Text(item.value).fontWeight(.semibold)
                        Text(item.name).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }.fixedSize(horizontal: false, vertical: true)
                }.buttonStyle(WorkspaceButtonStyle(selected: marked))
                .accessibilityAddTraits(marked ? .isSelected : [])
                .accessibilityIdentifier("shion.answer.option." + item.id)
            }
        }
    }

    private func indicator(_ active: Bool) -> some View {
        Image(systemName: active ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(active ? p.ink : Color.secondary).imageScale(.medium)
    }

    private var comparison: some View {
        let headers = block.dataTable?.columns ?? [tr("desk.time"), tr("desk.select"), tr("desk.details")]
        return VStack(alignment: .leading, spacing: 3) {
            if headers.count <= 3 {
                row(cells: headers, mark: nil).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 7)
            }
            ForEach(options) { item in
                let marked = item.id == active?.id
                Button { pick(item) } label: {
                    if headers.count <= 3 {
                        row(cells: item.fields, mark: marked)
                    } else {
                        HStack(alignment: .top) {
                            indicator(marked)
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(item.fields.indices, id: \.self) { i in
                                    if headers.indices.contains(i) {
                                        Text("\(Text(headers[i]).foregroundColor(.secondary))  \(item.fields[i])")
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.buttonStyle(WorkspaceButtonStyle(selected: marked, inset: 7)).font(.callout)
                    .foregroundStyle(marked ? p.ink : Color.primary)
                    .accessibilityAddTraits(marked ? .isSelected : [])
                    .accessibilityIdentifier("shion.answer.option." + item.id)
            }
        }
    }

    private func row(cells: [String], mark: Bool?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if let mark { indicator(mark).frame(width: 16) } else { Color.clear.frame(width: 16, height: 1) }
            ForEach(cells.indices, id: \.self) { i in
                Text(cells[i]).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func choice(_ item: AnswerOption) -> AnswerSelection {
        AnswerSelection(entryId: entry, blockId: block.blockId, itemId: item.id)
    }

    private func pick(_ item: AnswerOption, confirm: Bool = false) {
        if entry.isEmpty {
            pauseFollow()
            store.composerDraft(for: thread).preview = choice(item)
            return
        }
        if !quick, let file = store.readingFile, turn.contextReceipts.flatMap(\.items).contains(where: {
            $0.reference.source.kind == .library && $0.reference.source.sourceId == file.fileId &&
            ($0.state == .sent || $0.state == .truncated) && ($0.version == nil || $0.version == (file.etag ?? file.updatedAt))
        }) {
            store.readingHighlight = ShionReadingHighlight(fileId: file.fileId, phrase: item.value)
        }
        if confirm && store.isDemoPreview { localDecision = [block.title, item.label].compactMap { $0 }.joined(separator: " · ") }
        store.selectAnswer(choice(item), in: thread, confirm: confirm)
    }

    private func follow(_ item: AnswerOption) {
        let draft = quick ? store.quickDraft : store.composerDraft(for: thread)
        draft.choice = choice(item)
        draft.choiceLabel = item.label
        if draft.promptText.isEmpty { draft.promptText = tr("desk.followText") }
        if quick { store.requestQuickAskFocus() } else { store.composerFocusRequest &+= 1 }
    }
}
