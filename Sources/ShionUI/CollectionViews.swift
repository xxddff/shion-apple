import SwiftUI
import ShionKit

/// The header always gets its intrinsic height. Only the results area may
/// expand, including when a search has no matches or the store is empty.
struct CollectionPage<Header: View, Results: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let header: () -> Header
    @ViewBuilder let results: () -> Results

    var body: some View {
        VStack(spacing: 0) {
            header()
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            results().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(WorkspacePalette(scheme).paper)
    }
}

struct CollectionFilters<Content: View>: View {
    @Environment(\.shionSnapshotRendering) private var snapshot
    @ViewBuilder let content: () -> Content

    var body: some View {
        if snapshot { strip }
        else {
            ScrollView(.horizontal, showsIndicators: false) { strip }
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var strip: some View {
        HStack(spacing: 5) { content() }
            .padding(.horizontal, 15).padding(.bottom, 10)
    }
}

struct CollectionFilter: View {
    let title: String
    var symbol: String?
    var count: Int?
    let selected: Bool
    let choose: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = WorkspacePalette(scheme)
        Button(action: choose) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(title)
                if let count { Text("\(count)").monospacedDigit().foregroundStyle(.secondary) }
            }
            .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? p.ink : Color.primary.opacity(0.75))
            .padding(.horizontal, 4)
        }.buttonStyle(WorkspaceButtonStyle(selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .fixedSize()
    }
}

struct CollectionSearch: View {
    let placeholder: String
    @Binding var query: String
    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var snapshot
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            if snapshot {
                Text(query.isEmpty ? placeholder : query).lineLimit(1).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(placeholder, text: $query).textFieldStyle(.plain)
                    .accessibilityIdentifier("shion.collection.search")
            }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel(ShionL10n.string("quickask.clear", language: lang))
            }
        }
        .font(.body)
        .padding(.horizontal, 10).frame(minHeight: 33)
        .background(WorkspacePalette(scheme).sidebar, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct CollectionPlaceholder: View {
    let symbol: String
    let title: String
    let subtitle: String
    let actionTitle: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = WorkspacePalette(scheme)
        VStack(spacing: 11) {
            Image(systemName: symbol).font(.system(size: 26, weight: .regular))
                .foregroundStyle(p.ink).frame(width: 56, height: 56)
                .background(p.tint, in: RoundedRectangle(cornerRadius: 18))
                .accessibilityHidden(true).padding(.bottom, 3)
            Text(title).font(.system(size: 18, weight: .semibold)).multilineTextAlignment(.center)
            Text(subtitle).font(.system(size: 14)).foregroundStyle(.secondary)
                .lineSpacing(4).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 350)
            Button(action: action) {
                HStack(spacing: 5) { Text(actionTitle); Image(systemName: "chevron.right").font(.caption2.weight(.semibold)) }
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(p.ink)
            }.buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("shion.collection.emptyAction")
        }.padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}
