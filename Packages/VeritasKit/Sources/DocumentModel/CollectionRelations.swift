import Foundation

public extension CollectionRecord {
    var relationTitle: String {
        if let text = pageText, !text.isEmpty { return String(text.prefix(80)) }
        return "Record \(id.uuidString.prefix(8))"
    }

    func relationTitle(in fields: [CollectionField]) -> String {
        for field in fields where field.kind == .text {
            if case .text(let value) = values[field.id], !value.isEmpty { return String(value.prefix(80)) }
        }
        return relationTitle
    }

    var relationTargets: Set<CollectionRelation> {
        var result = Set<CollectionRelation>()
        for case .relation(let links) in values.values { result.formUnion(links) }
        return result
    }
}

public enum CollectionLinkLabel: Equatable, Sendable {
    case available(collection: String, title: String)
    case missingCollection, missingRecord, trashed, unreadable
}

public enum CollectionLinkError: LocalizedError {
    case unavailable
    public var errorDescription: String? {
        "A new link points to an unavailable record. Remove the link or restore the record and try again."
    }
}

/// A related page is a read-only inspection of one target. Returning to an
/// ancestor pops the intervening path. No traversal follows links automatically.
public struct CollectionLinkPath: Sendable {
    public private(set) var targets: [CollectionRelation]
    public init(_ first: CollectionRelation) { targets = [first] }
    public var current: CollectionRelation { targets[targets.count - 1] }

    public mutating func open(_ target: CollectionRelation) {
        if let i = targets.firstIndex(of: target) {
            targets.removeSubrange((i + 1)..<targets.count)
        } else {
            targets.append(target)
        }
    }

    public mutating func back() {
        if targets.count > 1 { targets.removeLast() }
    }
}
