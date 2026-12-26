import XCTest
import SwiftUI
import DocumentModel
@testable import Veritas

final class DocsNavigationStateTests: XCTestCase {
    @MainActor
    func testOutlineListsEveryPageOnceAndOnlyMarksCellPages() async {
        let ordinary = TextBlock(kind: .page)
        var cell = TextBlock(kind: .page)
        cell.isCellPage = true
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Ordinary\nCell")
        note.textBlocks = [ordinary, cell]
        let index = TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks)
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index,
                                         rich: NSAttributedString(string: note.richBodyPlainText), caret: 0)
        let pages = DocsCellPages(note).entries
        for live in [Optional(snapshot), nil] {
            let rows = DocsInspectorProjection.outline(snapshot: live, headings: [], cellPages: pages)
            XCTAssertEqual(rows.map(\.id), [ordinary.id, cell.id])
            XCTAssertEqual(rows.map(\.isCellPage), [false, true])
        }
    }

    func testTransientInspectorMemoryFollowsTheRootAndStaysInOneWindow() throws {
        let scene = DocsRailSession()
        let a = UUID(), b = UUID(), branch = UUID()
        var saved = DocsNavigationState()
        saved.tab = .find
        saved.find = .init(query: "private", replacement: "next", match: 3)
        saved.memory.showReplace = true
        saved.memory.findBodyLimit = 450
        saved.memory.foldedIDs = [branch]
        saved.memory.taskRow = branch
        saved.memory.findRow = "match"
        saved.memory.attachmentRow = "image"
        scene.cache[a] = saved
        scene.cache[b] = DocsNavigationState()
        let original = try XCTUnwrap(scene.cache[a])
        XCTAssertEqual(original.tab, .find)
        XCTAssertEqual(original.find, saved.find)
        XCTAssertEqual(original.memory.foldedIDs, [branch])
        XCTAssertTrue(original.memory.showReplace)
        XCTAssertEqual(original.memory.findBodyLimit, 450)
        XCTAssertEqual(original.memory.attachmentRow, "image")
        XCTAssertEqual(original.memory.taskRow, branch)
        XCTAssertEqual(original.memory.findRow, "match")
        XCTAssertEqual(scene.cache[b]?.find.query, "")
        XCTAssertNil(DocsRailSession().cache[a])
        for _ in 0..<12 { scene.cache[UUID()] = DocsNavigationState() }
        XCTAssertNil(scene.cache[a])
    }

    func testMovedChildKeepsIdentityAndOnlyItsAncestorsUnfold() {
        let old = TextBlock(kind: .page)
        let child = TextBlock(kind: .page, depth: 1)
        let new = TextBlock(kind: .page)
        var saved = DocsNavigationState()
        saved.route.path = [old.id, child.id]
        saved.route.folded = [old.id, new.id]
        saved.memory.foldedIDs = [old.id, child.id]
        saved.memory.outlineRow = child.id
        let moved = TextBlockIndex("Old\nNew\nRenamed", saved: [old, new, child])
        XCTAssertFalse(saved.reconcile(with: moved))
        XCTAssertEqual(saved.route.path, [new.id, child.id])
        XCTAssertEqual(saved.route.folded, [old.id])
        XCTAssertEqual(saved.memory.foldedIDs, [old.id, child.id])
        XCTAssertTrue(saved.reconcile(with: TextBlockIndex("Old\nNew", saved: [old, new])))
        XCTAssertEqual(saved.route.current, new.id)
        XCTAssertNil(saved.memory.outlineRow)
        XCTAssertEqual(saved.memory.foldedIDs, [old.id])
    }

    @MainActor
    func testOriginCapturesBothGenerationsAndInvalidatesReopenedSameID() async throws {
        let scene = DocsRailSession()
        let note = UUID(), block = UUID()
        var path = [block]
        var revision = 1
        var edit = 0
        var saves = 0
        func editor(_ lease: DocsPaneLease) -> DocsRailSession.Editor {
            .init(id: note, hasDraft: false, sidebar: nil, lease: lease,
                  location: { (path, revision, edit) }, checkpoint: { saves += 1 }, flush: { true })
        }
        let lease = DocsPaneLease()
        scene.editors[.secondary] = editor(lease)
        let first = try XCTUnwrap(scene.origin(.secondary, focus: .primary))
        XCTAssertNotEqual(first, scene.origin(.secondary, focus: .secondary))
        path = []
        XCTAssertNotEqual(first, scene.origin(.secondary, focus: .primary))
        path = [block]
        revision += 1
        XCTAssertNotEqual(first, scene.origin(.secondary, focus: .primary))
        revision -= 1
        edit += 1
        XCTAssertNotEqual(first, scene.origin(.secondary, focus: .primary))
        edit = 0
        scene.retire(.secondary)
        scene.retire(.secondary)
        XCTAssertTrue(lease.retired)
        XCTAssertEqual(saves, 1)
        scene.editors[.secondary] = editor(DocsPaneLease())
        XCTAssertNotEqual(first, scene.origin(.secondary, focus: .primary))
    }

    func testAStaleCompletionCannotEndANewerOperation() throws {
        let scene = DocsRailSession()
        let source = UUID(), target = UUID(), block = UUID()
        let origin = DocsNavigationOrigin(scene: scene.scene, owner: UUID(), role: .secondary,
                                          note: source, focus: .secondary, path: [], revision: 0, edit: 0)
        let first = DocsNavigationAction.block(.secondary, .init(noteID: target, blockID: block))
            .ticket(from: origin, primary: UUID(), secondary: source)
        XCTAssertEqual(first.block, block)
        XCTAssertEqual(first.target, target)
        let next = DocsNavigationAction.swap.ticket(from: origin, primary: target, secondary: source)
        XCTAssertThrowsError(try DocsRailSession().begin(first))
        try scene.begin(first)
        XCTAssertThrowsError(try scene.begin(next))
        scene.finish(first)
        try scene.begin(next)
        scene.finish(first)
        XCTAssertEqual(scene.active, next)
        scene.finish(next)
        XCTAssertNil(scene.active)
    }

    @MainActor
    func testLateLoadFlushOrSaveCannotPublish() async {
        let source = VeritasDocument(layoutMode: .textDocument)
        let target = VeritasDocument(layoutMode: .textDocument)
        for stage in ["load", "flush", "save"] {
            var valid = true
            var writes = 0
            XCTAssertThrowsError(try DocsNavigationTransaction.run(
                .openDoc(.primary, target.id), primary: source.id, secondary: nil,
                current: { $0 == .primary ? source : nil },
                load: { _ in valid = stage != "load"; return target }, valid: { valid },
                flush: { _, _ in valid = stage != "flush"; return true },
                save: { _ in writes += 1; valid = stage != "save" },
                publish: { _ in XCTFail("Late navigation") }
            ))
            XCTAssertEqual(writes, stage == "save" ? 1 : 0)
        }
    }

    @MainActor
    func testFailedSwapKeepsBothOwnersAndCanRetry() async throws {
        let left = VeritasDocument(layoutMode: .textDocument)
        let right = VeritasDocument(layoutMode: .textDocument)
        for fail in [left.id, right.id] {
            var attempted = [UUID]()
            var published = false
            XCTAssertThrowsError(try DocsNavigationTransaction.run(
                .swap, primary: left.id, secondary: right.id,
                current: { $0 == .primary ? left : right },
                load: { _ in XCTFail(); return left }, flush: { _, _ in true },
                save: { doc in
                    attempted.append(doc.id)
                    if doc.id == fail { throw CocoaError(.fileWriteOutOfSpace) }
                }, publish: { _ in published = true }
            ))
            XCTAssertFalse(published)
            XCTAssertEqual(attempted, fail == left.id ? [left.id] : [left.id, right.id])
        }
        var saved = [UUID]()
        var published = false
        try DocsNavigationTransaction.run(
            .swap, primary: left.id, secondary: right.id, current: { $0 == .primary ? left : right },
            load: { _ in XCTFail(); return left }, flush: { _, _ in true },
            save: { saved.append($0.id) }, publish: { _ in published = true }
        )
        XCTAssertTrue(published)
        XCTAssertEqual(saved, [left.id, right.id])
    }

    @MainActor
    func testBacklinkToLivePeerNeverReadsOrWritesDisk() async throws {
        let source = VeritasDocument(layoutMode: .textDocument)
        let block = TextBlock(kind: .page)
        var peer = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Live")
        peer.textBlocks = [block]
        let action = DocsNavigationAction.block(.secondary, .init(noteID: peer.id, blockID: block.id))
        var published = false
        try DocsNavigationTransaction.run(
            action, primary: peer.id, secondary: source.id,
            current: { $0 == .primary ? peer : source },
            load: { _ in XCTFail(); return peer },
            flush: { _, _ in XCTFail(); return false }, save: { _ in XCTFail() },
            publish: { XCTAssertNil($0); published = true }
        )
        XCTAssertTrue(published)
        peer.textBlocks = [TextBlock()]
        XCTAssertThrowsError(try DocsNavigationTransaction.run(
            action, primary: peer.id, secondary: source.id,
            current: { $0 == .primary ? peer : source },
            load: { _ in XCTFail(); return peer },
            flush: { _, _ in XCTFail(); return false }, save: { _ in XCTFail() }, publish: { _ in XCTFail() }
        ))
    }

    @MainActor
    func testSecondaryLinkLoadsThenFlushesOnlyTheDocBesideEitherCanvas() async throws {
        for layout in [CanvasLayoutMode.whiteboard, .seamless, .singlePage] {
            let canvas = VeritasDocument(layoutMode: layout)
            let source = VeritasDocument(layoutMode: .textDocument)
            let paragraph = TextBlock()
            var target = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Link")
            target.textBlocks = [paragraph]
            var steps = [String]()
            try DocsNavigationTransaction.run(
                .block(.secondary, .init(noteID: target.id, blockID: paragraph.id)),
                primary: canvas.id, secondary: source.id, current: { $0 == .primary ? canvas : source },
                load: { _ in steps.append("read"); return target },
                flush: { role, doc in
                    XCTAssertEqual(role, .secondary)
                    XCTAssertEqual(doc.id, source.id)
                    steps.append("flush")
                    return true
                }, save: { doc in XCTAssertEqual(doc.id, source.id); steps.append("save") },
                publish: { doc in XCTAssertEqual(doc?.id, target.id); steps.append("publish") }
            )
            XCTAssertEqual(steps, ["read", "flush", "save", "publish"])
        }
    }
}
