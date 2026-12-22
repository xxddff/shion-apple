#if os(macOS)
import XCTest
import ShionKit
import ShionProtocol
@testable import ShionUI

final class MacGraphNeighborhoodTests: XCTestCase {
    private func graph(_ pairs: [(String, String)]) -> ShionObjectGraph {
        let doc = LibraryFileItem(fileId: "file", filename: "Notes", relativePath: "Notes", mimeType: "text/markdown",
                                  sizeBytes: 123, etag: "v1", mediaKind: .markdown, indexStatus: .indexed,
                                  createdAt: "", updatedAt: "")
        let rows = pairs.enumerated().map { index, pair in
            GraphRelation(relationId: "\(index)", revision: "r1", fileId: doc.fileId, fileRevision: "v1",
                          line: index + 1, state: .accepted, kind: .statement, subject: pair.0,
                          predicate: "link \(index)", object: pair.1, recordedAt: "",
                          subjectKey: pair.0, objectKey: pair.1)
        }
        let entities = Set(pairs.flatMap { [$0.0, $0.1] }).sorted().map {
            GraphEntity(key: $0, label: $0, category: "entity", aliases: [], changeIds: [])
        }
        let arcs = rows.map {
            GraphArc(fromKey: $0.subject, toKey: $0.object, predicate: $0.predicate, claimId: $0.relationId)
        }
        return ShionObjectGraph(threads: [], files: [doc], insights: [], turns: [:], relations: rows,
                                maintenance: GraphMaintenance(changes: [], entities: entities, arcs: arcs))
    }

    func testTwoStepsPreserveDirectionsAndProofWithoutFollowingCommonDocuments() throws {
        let network = graph([("helper", "study"), ("project", "study"), ("study", "week"),
                             ("study", "group"), ("helper", "form"), ("form", "outside"), ("other", "team")])
        let map = MacGraphNeighborhood(graph: network, focus: .entity("study"), width: 690)
        XCTAssertEqual(map.nodes.count, 6)
        XCTAssertFalse(map.truncated)
        XCTAssertEqual(Set(map.branches.compactMap(\.claimId)), Set(["0", "1", "2", "3", "4"]))
        XCTAssertTrue(map.otherLinks.isEmpty)
        let center = try XCTUnwrap(map.positions[.entity("study")])
        XCTAssertLessThan(try XCTUnwrap(map.positions[.entity("helper")]).x, center.x)
        XCTAssertGreaterThan(try XCTUnwrap(map.positions[.entity("week")]).x, center.x)
        let incoming = try XCTUnwrap(map.attachment(for: "study", toward: "helper"))
        let other = try XCTUnwrap(map.attachment(for: "study", toward: "project"))
        XCTAssertLessThan(incoming.x, center.x)
        XCTAssertNotEqual(incoming.y, other.y)
        XCTAssertLessThan(abs(incoming.y - center.y), 33)
        XCTAssertNotNil(map.positions[.entity("form")])
        XCTAssertNil(map.positions[.entity("outside")])
        XCTAssertNil(map.positions[.entity("other")])
        XCTAssertNil(map.positions[.file("file")])
        try assertNoOverlap(map)
    }

    func testCyclesReciprocalAndParallelClaimsRemainIndividuallyReviewable() throws {
        let network = graph([("a", "b"), ("b", "a"), ("a", "b"), ("b", "c"), ("c", "a")])
        let map = MacGraphNeighborhood(graph: network, focus: .entity("a"), width: 560)
        XCTAssertEqual(Set(map.nodes.map(\.title)), Set(["a", "b", "c"]))
        XCTAssertEqual(map.branches.count, 2)
        XCTAssertEqual(map.otherLinks.count, 3)
        XCTAssertEqual((map.branches + map.otherLinks).compactMap(\.claimId).sorted(), ["0", "1", "2", "3", "4"])
        try assertNoOverlap(map)
    }

    func testDenseNeighborhoodKeepsDirectLinksFirstAndLeavesDetailsIntact() throws {
        let pairs = (0..<22).map { ("a", "child-\($0)") } + [("child-0", "further")]
        let network = graph(pairs)
        let map = MacGraphNeighborhood(graph: network, focus: .entity("a"), width: 520)
        XCTAssertTrue(map.truncated)
        XCTAssertEqual(map.nodes.count, 18)
        XCTAssertNil(map.positions[.entity("further")])
        XCTAssertEqual(network.connections(of: .entity("a")).flatMap(\.arcs).count, 22)
        try assertNoOverlap(map)
    }

    private func assertNoOverlap(_ map: MacGraphNeighborhood) throws {
        var frames: [CGRect] = []
        for node in map.nodes {
            let center = try XCTUnwrap(map.positions[node.id])
            let frame = CGRect(x: center.x - map.nodeWidth / 2, y: center.y - 33, width: map.nodeWidth, height: 66)
            XCTAssertTrue(CGRect(origin: .zero, size: map.size).contains(frame))
            XCTAssertFalse(frames.contains(where: { $0.intersects(frame) }))
            frames.append(frame)
        }
    }
}
#endif
