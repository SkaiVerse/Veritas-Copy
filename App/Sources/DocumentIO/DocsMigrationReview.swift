import Foundation
import CryptoKit
import FileParsers

/// Anonymous, in-memory preview only. Callers must supply a source identity
/// independent of its display title and an explicit destination identity.
struct DocsMigrationReview: Sendable {
    enum Input: Sendable {
        case markdown(Data)
        case bundle([TextBundleReview.Member])
        case unsupported
    }
    struct Source: Sendable {
        let id: String
        let title: String
        let input: Input
    }
    struct Receipt: Sendable, Hashable {
        let source: String
        let destination: UUID
        let digest: Data
    }
    enum Result: Sendable {
        case ready(Receipt, ParsedMarkdownDocument, [TextBundleReview.Member], [String])
        case alreadyImported
        case changed
        case ambiguous
        case failed(String)
    }
    let results: [Result]

    static func inspect(_ sources: [Source], destination: UUID, verified: Set<Receipt>) async throws -> Self {
        try Task.checkCancellation()
        guard !sources.isEmpty, sources.count <= 1000 else { throw TextBundleReview.Failure.excess }
        let prior = Dictionary(grouping: verified.filter { $0.destination == destination }, by: \.source)
        let counts = Dictionary(grouping: sources, by: \.id)
        var remaining = 64 * 1024 * 1024
        var rows = [Result]()
        for source in sources {
            try Task.checkCancellation()
            guard !source.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  counts[source.id]?.count == 1, (prior[source.id]?.count ?? 0) <= 1 else {
                rows.append(.ambiguous)
                continue
            }
            do {
                let files: [TextBundleReview.Member]
                let type: String
                switch source.input {
                case .unsupported: throw TextBundleReview.Failure.unsupported
                case .markdown(let data):
                    type = "markdown"
                    files = [.init(path: "text.md", bytes: data)]
                case .bundle(let members):
                    guard members.count <= 1002 else { throw TextBundleReview.Failure.excess }
                    type = "bundle"
                    files = members
                }
                guard files.allSatisfy({ $0.path.utf8.count <= 262 }) else { throw TextBundleReview.Failure.invalid }
                var size = 0
                for file in files {
                    guard file.bytes.count <= remaining - size else { throw TextBundleReview.Failure.excess }
                    size += file.bytes.count
                }
                remaining -= size
                var hash = SHA256()
                func include(_ data: Data) {
                    var count = UInt64(data.count).bigEndian
                    withUnsafeBytes(of: &count) { hash.update(bufferPointer: $0) }
                    hash.update(data: data)
                }
                include(Data(type.utf8))
                for file in files.sorted(by: { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }) {
                    try Task.checkCancellation()
                    include(Data(file.path.utf8))
                    include(file.bytes)
                }
                let key = Receipt(source: source.id, destination: destination, digest: Data(hash.finalize()))
                if let previous = prior[source.id]?.first {
                    rows.append(previous == key ? .alreadyImported : .changed)
                    continue
                }
                switch source.input {
                case .markdown(let data):
                    let parsed = try MarkdownImporter.parse(data: data, fallbackTitle: source.title)
                    rows.append(.ready(key, parsed, [], []))
                case .bundle:
                    let review = try TextBundleReview(files, title: source.title)
                    rows.append(.ready(key, review.document, review.assets, review.unused))
                case .unsupported: throw TextBundleReview.Failure.unsupported
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                rows.append(.failed(error.localizedDescription))
            }
        }
        try Task.checkCancellation()
        return Self(results: rows)
    }
}
