import XCTest
import DocumentModel
@testable import Veritas

final class DocsFoldersTests: XCTestCase {
    private func card(_ title: String, _ subject: UUID? = nil, favorite: Bool = false) -> NoteCardSummary {
        NoteCardSummary(from: VeritasDocument(title: title, subjectId: subject, isFavorite: favorite,
                                               layoutMode: .textDocument))
    }

    func testStableFoldersCountOnlyLatestActiveRootDocs() throws {
        let first = LibraryDivider(name: "First", isCollapsed: true)
        let last = LibraryDivider(name: "Last", sortOrder: 4)
        let root = LibrarySubject(name: "Study", dividerId: first.id)
        let child = LibrarySubject(name: "Notes", colorHex: "#123456", parentSubjectId: root.id)
        let empty = LibrarySubject(name: "Notes", dividerId: last.id)
        let other = LibrarySubject(name: "Independent")
        let source = DocsFolderSource(dividers: [last, first], subjects: [other, empty, child, root])
        let moved = card("First", root.id)
        var current = moved
        current.modifiedAt.addTimeInterval(10)
        current.title = "Renamed"
        current.subjectId = child.id
        current.isFavorite = true
        let old = card("Trashed", child.id, favorite: true)
        var deleted = old
        deleted.deletedAt = old.modifiedAt.addingTimeInterval(20)
        let ink = NoteCardSummary(from: VeritasDocument(subjectId: root.id, isFavorite: true, layoutMode: .whiteboard))
        let loose = card("Loose")
        let tree = DocsFolders(source, notes: [current, moved, ink, deleted, old, loose, card("Direct", root.id)])
        XCTAssertEqual(tree.docs.count, 3)
        XCTAssertEqual(tree.favorites, [current])
        XCTAssertEqual(tree.contents(.unfiled), [loose])
        XCTAssertEqual(tree.contents(.subject(child.id)), [current])
        XCTAssertEqual(tree.row(.divider(first.id))?.count, 2)
        XCTAssertEqual(tree.row(.subject(root.id))?.count, 2)
        XCTAssertEqual(tree.row(.subject(empty.id))?.count, 0)
        XCTAssertEqual(tree.row(.subject(child.id))?.color, child.colorHex)
        XCTAssertEqual(tree.path(current), "First › Study › Notes")
        XCTAssertEqual(tree.row(.subject(empty.id))?.path, "Last › Notes")
        XCTAssertEqual(tree.visibleRows(expanded: []).map(\.id),
                       [.unfiled, .divider(first.id), .divider(last.id), .subject(other.id)])
        XCTAssertEqual(tree.visibleRows(expanded: [.divider(first.id), .subject(root.id)]).map(\.name),
                       ["Unfiled", "First", "Study", "Notes", "Last", "Independent"])
        XCTAssertTrue(source.dividers[1].isCollapsed)
        XCTAssertEqual(source.subjects, [other, empty, child, root])
    }

    func testCyclesUnknownParentsAndAmbiguityNeverReassignOrAllowCreation() {
        let a = UUID(), b = UUID()
        let unknown = LibrarySubject(name: "Missing", parentSubjectId: UUID())
        let orphan = LibrarySubject(name: "Orphan", dividerId: UUID())
        let ambiguous = LibrarySubject(name: "Duplicate")
        let source = DocsFolderSource(subjects: [
            LibrarySubject(id: a, name: "A", parentSubjectId: b),
            LibrarySubject(id: b, name: "B", parentSubjectId: a), unknown, orphan, ambiguous, ambiguous
        ])
        let missing = card("Gone", UUID())
        let tree = DocsFolders(source, notes: [missing, card("A", a), card("B", b), card("Child", unknown.id)])
        XCTAssertEqual(tree.rows.count, Set(tree.rows.map(\.id)).count)
        XCTAssertEqual(tree.row(.unresolved)?.count, 4)
        XCTAssertEqual(tree.contents(.unresolved), [missing])
        XCTAssertTrue(tree.contents(.unfiled).isEmpty)
        for id in [a, b, unknown.id, orphan.id, ambiguous.id] {
            XCTAssertEqual(tree.row(.subject(id))?.canCreate, false)
        }
    }

    func testSceneTabsReconcileByIdentityWithoutSavingTitlesOrEditors() throws {
        let parent = TextBlock(kind: .page)
        let child = TextBlock(kind: .page, depth: 1)
        var note = VeritasDocument(title: "Private title", layoutMode: .textDocument, richBodyPlainText: "First\nSecond")
        note.textBlocks = [parent, child]
        let peer = UUID(), third = UUID()
        var tabs = DocsTabHistory()
        for id in [note.id, peer, note.id, third] { tabs.visit(id) }
        XCTAssertEqual(tabs.open, [note.id, peer, third])
        XCTAssertEqual(tabs.replacement(excluding: [note.id, peer]), third)
        tabs.remember(note.id, path: [parent.id, child.id])
        tabs.close(note.id)
        let data = try JSONEncoder().encode(tabs)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Private title"))
        var restored = try JSONDecoder().decode(DocsTabHistory.self, from: data)
        XCTAssertEqual(restored.closed, [note.id])
        restored.visit(note.id)
        XCTAssertTrue(restored.closed.isEmpty)
        note.title = "Moved"
        note.subjectId = UUID()
        XCTAssertEqual(restored.restoredRoute(for: note).current, child.id)
        note.textBlocks = [parent]
        note.richBodyPlainText = "First"
        XCTAssertEqual(restored.restoredRoute(for: note).current, parent.id)
        restored.close(peer)
        restored.prune(valid: [third])
        XCTAssertEqual(restored.open, [third])
        XCTAssertNil(restored.replacement(excluding: [third]))
        XCTAssertTrue(restored.closed.isEmpty && restored.paths.isEmpty)
    }

    func testCreateRequiresMatchingVisiblePathAndKeepsUnfiledVirtual() throws {
        let parent = LibrarySubject(name: "Parent")
        let child = LibrarySubject(name: "Child", parentSubjectId: parent.id)
        var source = DocsFolderSource(subjects: [parent, child])
        let request = DocsNewDocument(title: " Test ", subject: child.id, path: "Parent › Child")
        let result = try request.make(in: source, paper: .dark, narrow: true)
        XCTAssertEqual(result.title, "Test")
        XCTAssertEqual(result.layoutMode, .textDocument)
        XCTAssertEqual(result.subjectId, child.id)
        source.subjects[0].name = "Renamed"
        XCTAssertThrowsError(try request.make(in: source, paper: .white, narrow: false))
        source.subjects.removeAll()
        XCTAssertThrowsError(try request.make(in: source, paper: .white, narrow: false))
        let empty = DocsFolders(source, notes: [])
        XCTAssertEqual(empty.row(.unfiled)?.canCreate, false)
        XCTAssertTrue(empty.destinations.isEmpty)
    }

    @MainActor
    func testExplicitCreationSavesOnlyAfterFlushAndPublishesOnlyOnSuccess() async throws {
        enum Failure: Error { case draft, outgoing, incoming, none }
        let primary = VeritasDocument(layoutMode: .singlePage)
        let source = VeritasDocument(layoutMode: .textDocument)
        let subject = LibrarySubject(name: "Folder")
        let folders = DocsFolderSource(subjects: [subject])
        let request = DocsNewDocument(title: "New", subject: subject.id, path: subject.name)
        for failure in [Failure.draft, .outgoing, .incoming, .none] {
            var saved = [UUID]()
            var published: UUID?
            do {
                try DocsNavigationTransaction.run(
                    .create(.secondary, request), primary: primary.id, secondary: source.id,
                    current: { $0 == .primary ? primary : source },
                    load: { _ in XCTFail("Create cannot load or replace an existing target"); return primary },
                    create: { try $0.make(in: folders, paper: .white, narrow: true) },
                    flush: { role, _ in XCTAssertEqual(role, .secondary); return failure != .draft },
                    save: { note in
                        if failure == .outgoing || (note.id != source.id && failure == .incoming) { throw failure }
                        saved.append(note.id)
                    }, publish: { published = $0?.id }
                )
                XCTAssertEqual(failure, .none)
                XCTAssertEqual(saved, [source.id, try XCTUnwrap(published)])
            } catch {
                XCTAssertNotEqual(failure, .none)
                XCTAssertNil(published)
                XCTAssertEqual(saved, failure == .incoming ? [source.id] : [])
            }
        }
    }

    @MainActor
    func testStaleDocSummaryCannotOpenHandwriting() async {
        let left = VeritasDocument(layoutMode: .textDocument)
        let canvas = VeritasDocument(layoutMode: .whiteboard)
        XCTAssertThrowsError(try DocsNavigationTransaction.run(
            .openDoc(.primary, canvas.id), primary: left.id, secondary: nil, current: { $0 == .primary ? left : nil },
            load: { _ in canvas }, flush: { _, _ in XCTFail(); return false },
            save: { _ in XCTFail() }, publish: { _ in XCTFail() }
        ))
    }

    func testCustomizeRoundTripAndLiteralPinsAreIndependentOfLibraryTags() throws {
        var prefs = DocsFolderPreferences()
        prefs.order.reverse()
        prefs.hidden = [.starred]
        prefs.shortcutsHidden = [.calendar]
        for raw in [" #Work ", "work", "two tags", "#", "東京", "a+b"] { prefs.pin(raw) }
        XCTAssertEqual(prefs.pins, ["Work", "東京", "a+b"])
        XCTAssertTrue(DocsFolderPreferences.contains("work", in: "See #Work."))
        XCTAssertTrue(DocsFolderPreferences.contains("東京", in: "#東京"))
        XCTAssertTrue(DocsFolderPreferences.contains("a+b", in: "#a+b"))
        XCTAssertFalse(DocsFolderPreferences.contains("work", in: "path/#work #workshop #work/home"))
        let data = try JSONEncoder().encode(prefs)
        XCTAssertEqual(try JSONDecoder().decode(DocsFolderPreferences.self, from: data), prefs)
        XCTAssertTrue(DocsFolderPreferences().pins.isEmpty)
    }
}
