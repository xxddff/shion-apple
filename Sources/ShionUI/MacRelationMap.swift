#if os(macOS)
import SwiftUI
import ShionKit
import ShionProtocol

/// Two steps from the selected object. Each object occupies one position even
/// when reached via several paths. Non-tree edges have their own labeled rows
/// so cycles and parallel claims never draw through the intervening objects.
struct MacGraphNeighborhood {
    typealias ID = ShionObjectGraph.ID
    let nodes: [ShionObjectGraph.Node]
    let positions: [ID: CGPoint]
    let branches: [GraphArc]
    let otherLinks: [GraphArc]
    let truncated: Bool
    let size: CGSize
    let nodeWidth: CGFloat

    /// Spread arrowheads over the side facing their neighbor, in screen order.
    func attachment(for key: String, toward neighbor: String) -> CGPoint? {
        guard let center = positions[.entity(key)], let target = positions[.entity(neighbor)] else { return nil }
        let right = target.x > center.x
        let side = branches.compactMap { arc -> CGPoint? in
            guard arc.fromKey == key || arc.toKey == key,
                  let point = positions[.entity(arc.fromKey == key ? arc.toKey : arc.fromKey)],
                  (point.x > center.x) == right else { return nil }
            return point
        }
        let index = side.filter { $0.y < target.y }.count
        let step = min(24, 44 / CGFloat(max(1, side.count - 1)))
        return CGPoint(x: center.x + (right ? 1 : -1) * nodeWidth / 2,
                       y: center.y + (CGFloat(index) - CGFloat(side.count - 1) / 2) * step)
    }

    init(graph: ShionObjectGraph, focus: ID, width: CGFloat) {
        var order = [focus]
        var ranks = [focus: 0]
        var firstLinks = [GraphArc]()
        var frontier = [focus]
        var more = false
        for depth in 1...2 {
            var next: [ID] = []
            for parent in frontier {
                for edge in graph.connections(of: parent) {
                    let child = edge.other(than: parent)
                    guard let arc = edge.arcs.first, ranks[child] == nil else { continue }
                    guard order.count < 18 else { more = true; continue }
                    let side = depth == 1 ? (edge.id.from == parent ? 1 : -1) : ranks[parent, default: 0]
                    ranks[child] = depth * side
                    order.append(child)
                    next.append(child)
                    firstLinks.append(arc)
                }
            }
            frontier = next
        }
        let visible = Set(order)
        var extra = [GraphArc]()
        for id in order {
            for edge in graph.connections(of: id) where edge.id.from == id && visible.contains(edge.id.to) {
                extra.append(contentsOf: edge.arcs.filter { !firstLinks.contains($0) })
            }
        }
        let groups = Dictionary(grouping: order) { ranks[$0, default: 0] }
        let columns = groups.keys.sorted()
        let count = CGFloat(columns.count)
        let rows = CGFloat(groups.values.map(\.count).max() ?? 1)
        let card = max(104, min(160, (width - 88 * (count - 1)) / count))
        let gap = max(88, min(122, (width - card * count) / max(1, count - 1)))
        let line = card * count + gap * (count - 1)
        let rowHeight: CGFloat = 88
        let canvas = CGSize(width: max(width, line), height: max(168, rows * rowHeight))
        var centers = [ID: CGPoint]()
        for (i, column) in columns.enumerated() {
            let ids = groups[column] ?? []
            let x = (canvas.width - line + card) / 2 + CGFloat(i) * (card + gap)
            for (j, id) in ids.enumerated() {
                let offset = CGFloat(j) - CGFloat(ids.count - 1) / 2
                centers[id] = CGPoint(x: x, y: canvas.height / 2 + offset * rowHeight)
            }
        }
        nodes = order.compactMap { graph.nodes[$0] }
        positions = centers
        branches = firstLinks
        otherLinks = extra
        truncated = more
        size = canvas
        nodeWidth = card
    }
}

struct MacRelationMap: View {
    let graph: ShionObjectGraph
    let focus: ShionObjectGraph.ID
    let width: CGFloat
    let visit: (ShionObjectGraph.ID) -> Void
    let inspect: (GraphArc) -> Void
    @Environment(\.shionLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    private var p: WorkspacePalette { WorkspacePalette(scheme) }

    var body: some View {
        let map = MacGraphNeighborhood(graph: graph, focus: focus, width: width - 60)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(ShionL10n.format("graph.mapSummary", map.nodes.count,
                                      map.branches.count + map.otherLinks.count, language: lang))
                    .fontWeight(.medium)
                Spacer()
                Text(ShionL10n.string("graph.mapHint", language: lang))
            }.font(.callout).foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                ZStack(alignment: .topLeading) {
                    ForEach(map.branches.indices, id: \.self) { i in
                        connection(map.branches[i], map: map)
                    }
                    ForEach(map.nodes) { node in
                        if let point = map.positions[node.id] {
                            card(node, width: map.nodeWidth).position(point)
                        }
                    }
                }
                .frame(width: map.size.width, height: map.size.height)
            }
            ForEach(map.otherLinks.indices, id: \.self) { i in
                let link = map.otherLinks[i]
                Button { inspect(link) } label: {
                    Label(description(link), systemImage: "point.3.connected.trianglepath.dotted")
                }.buttonStyle(.plain).foregroundStyle(p.ink)
            }
            if map.truncated {
                Text(ShionL10n.string("graph.mapLimit", language: lang))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 18).padding(.vertical, 12)
    }

    private func description(_ arc: GraphArc) -> String {
        [graph.nodes[.entity(arc.fromKey)]?.title, arc.predicate, graph.nodes[.entity(arc.toKey)]?.title]
            .compactMap { $0 }.joined(separator: " → ")
    }

    @ViewBuilder private func card(_ node: ShionObjectGraph.Node, width: CGFloat) -> some View {
        let selected = node.id == focus
        let box = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let content = VStack(spacing: 4) {
            Text(verbatim: node.title).font(.headline).lineLimit(2)
            if !node.aliases.isEmpty {
                Text(ShionL10n.string("graph.change.aliases", language: lang) + " · " + node.aliases.joined(separator: " / "))
                    .font(.caption).lineLimit(1)
            } else if let type = node.category, type != "value", type != "entity" {
                Text(verbatim: type).font(.caption).lineLimit(1)
            }
        }
        .foregroundStyle(selected ? p.buttonText : Color.primary)
        .padding(.horizontal, 8)
        .frame(width: width, height: 66)
        .background(selected ? p.ink : p.paper, in: box)
        .overlay(box.strokeBorder(selected ? p.ink : p.accent.opacity(0.35), lineWidth: 1))
        .contentShape(box)
        .help(node.title)
        if selected {
            content.accessibilityElement(children: .combine).accessibilityIdentifier("shion.map.focus")
        } else if case .entity(let id) = node.id {
            Button { visit(node.id) } label: { content }
                .buttonStyle(.plain).accessibilityIdentifier("shion.graph.entity." + id)
        }
    }

    @ViewBuilder private func connection(_ arc: GraphArc, map: MacGraphNeighborhood) -> some View {
        if let start = map.attachment(for: arc.fromKey, toward: arc.toKey),
           let target = map.attachment(for: arc.toKey, toward: arc.fromKey) {
            let direction: CGFloat = start.x < target.x ? 1 : -1
            let end = CGPoint(x: target.x - direction * 2, y: target.y)
            let midpoint = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            Path { path in
                path.move(to: start)
                path.addCurve(to: end, control1: CGPoint(x: midpoint.x, y: start.y),
                              control2: CGPoint(x: midpoint.x, y: end.y))
                path.move(to: CGPoint(x: end.x - 6 * direction, y: end.y - 4))
                path.addLine(to: end)
                path.addLine(to: CGPoint(x: end.x - 6 * direction, y: end.y + 4))
            }
            .stroke(p.accent.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            .allowsHitTesting(false)
            Button { inspect(arc) } label: {
                Text(verbatim: arc.predicate).font(.callout.weight(.medium)).lineLimit(1)
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .frame(maxWidth: abs(end.x - start.x) - 19)
                    .background(p.mist, in: Capsule())
            }
            .buttonStyle(.plain).foregroundStyle(p.ink)
            .help(description(arc))
            .accessibilityLabel(description(arc))
            .position(midpoint)
        }
    }
}
#endif
