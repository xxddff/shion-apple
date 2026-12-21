import SwiftUI
import ShionKit
import ShionProtocol

public struct ThreadsSidebarColumnView: View {
    public let store: ShionStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.shionLanguage) private var lang
    @State private var memory = false
    public init(store: ShionStore) { self.store = store }

    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }
    private var p: WorkspacePalette { WorkspacePalette(scheme) }
    private var active: ShionWorkspaceSection { store.activeWorkspaceSection }
    private var recent: [ThreadSummary] {
        let pinned = store.sidebarThreads
        var rows = Array(pinned.prefix(8))
        if let current = store.selectedThread, !rows.contains(where: { $0.threadId == current.threadId }) {
            rows.insert(current, at: 0)
        }
        return rows
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                DeskIcon(tr("desk.navigation"), "sidebar.left") { store.sidebarOpen = false }
                    .foregroundStyle(.secondary)
            }.frame(height: 40).padding(.trailing, 11)
            HStack(spacing: 9) {
                ShionMark(size: 32)
                Text("Shion").font(.system(size: 22, weight: .semibold)).tracking(-0.7)
                Spacer()
            }.padding(.horizontal, 20).padding(.top, 5).padding(.bottom, 22)
            VStack(spacing: 3) {
                Button { store.quickPanelHandler?() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "bolt").foregroundStyle(p.ink).font(.system(size: 16))
                        Text(tr("quickask.title")).fontWeight(.medium)
                        Spacer()
                        Text("⌥ Space").foregroundStyle(.secondary).font(.system(size: 11.5))
                    }
                    .padding(.horizontal, 12).frame(height: 41).contentShape(Rectangle())
                    .background(p.field, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.ink.opacity(0.18), lineWidth: 1))
                    .shadow(color: p.ink.opacity(0.08), radius: 3, y: 1)
                }.buttonStyle(.plain).padding(.bottom, 8).accessibilityIdentifier("shion.quick.open")
                row("square.and.pencil", tr("desk.new"), hint: "⌘ N") { store.beginDiscussion() }
                row("magnifyingglass", tr("desk.search"), hint: "⌘ K") { store.sidebarSearchRequest &+= 1 }
            }.padding(.horizontal, 13)
            ShionScrollArea {
                VStack(alignment: .leading, spacing: 2) {
                    section(tr("desk.active")) { store.sidebarSearchRequest &+= 1 }
                    ForEach(recent, id: \.threadId) { chat in
                        row(chat.returnTo != nil ? "arrow.turn.down.right" : chat.mode == .pinned ? "pin" : "bubble.left",
                            chat.title, selected: active == .conversation && store.selectedThread?.threadId == chat.threadId) {
                            store.endReading(); store.focusThread(chat.threadId)
                        }
                        .accessibilityIdentifier("shion.rail.thread." + chat.threadId)
                        .contextMenu {
                            Button(tr(chat.mode == .pinned ? "desk.unpin" : "desk.pin")) {
                                Task { do { try await store.pinThread(threadId: chat.threadId, pinned: chat.mode != .pinned) }
                                    catch { store.recordClientError(error) } }
                            }
                            Button(tr("threads.archive")) {
                                Task { do { try await store.archiveThread(threadId: chat.threadId) }
                                    catch { store.recordClientError(error) } }
                            }
                        }
                    }
                    section(tr("desk.files")) { store.focusLibrary() }
                    ForEach(store.libraryFiles.prefix(4), id: \.fileId) { file in
                        row(file.mediaKind.symbolName, file.filename,
                            selected: active == .library && store.selectedLibraryFileId == file.fileId) {
                            store.focusLibrary(file.fileId)
                        }.accessibilityIdentifier("shion.rail.file." + file.fileId)
                    }
                    row("books.vertical", tr("workspace.section.library"), selected: active == .library && store.libraryFiles.isEmpty) {
                        store.focusLibrary()
                    }
                    row("lightbulb", tr("workspace.section.insights"), selected: active == .insights) { store.focusInsights() }
                    ForEach(store.panelExtensions, id: \.extId) { ext in
                        row(ext.iconSymbol ?? "puzzlepiece.extension", ext.displayName, selected: store.selectedExtensionPanelId == ext.extId) {
                            store.focusExtensionPanel(ext.extId)
                        }
                    }
                }.padding(.horizontal, 13).padding(.bottom, 10)
            }
            HStack(spacing: 6) {
                row("brain", tr("memory.title")) { memory = true }
                DeskIcon(tr("workspace.toolbar.settings"), "gearshape") { store.requestOpenSettings() }
                    .accessibilityIdentifier("shion.settings.open")
                    .foregroundStyle(.secondary)
                    .overlay(alignment: .topTrailing) {
                        if store.connectionState != .connected && !store.isDemoPreview {
                            Circle().fill(.orange).frame(width: 7, height: 7)
                        }
                    }
            }.padding(.horizontal, 13).padding(.bottom, 14)
        }
        .font(.system(size: 14))
        .background(p.sidebar.ignoresSafeArea())
        .sheet(isPresented: $memory) { PersonalMemoryView(store: store, selectedSource: nil) }
    }

    private func section(_ title: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).fontWeight(.semibold)
            Spacer()
            Button(action: action) {
                HStack(spacing: 4) {
                    Text(tr("desk.all"))
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                }
            }.buttonStyle(WorkspaceButtonStyle(inset: 5))
        }.foregroundStyle(.secondary).font(.system(size: 12))
            .padding(.leading, 9).padding(.top, 15).padding(.bottom, 4)
    }

    private func row(_ icon: String, _ title: String, selected: Bool = false, hint: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 17)
                Text(title).lineLimit(1).fontWeight(selected ? .semibold : .regular)
                Spacer(minLength: 0)
                if let hint { Text(hint).font(.system(size: 11.5)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 3).frame(minHeight: 23)
            .foregroundStyle(selected ? p.ink : Color.primary.opacity(0.73))
        }.buttonStyle(WorkspaceButtonStyle(selected: selected, inset: 7)).help(title)
    }
}
