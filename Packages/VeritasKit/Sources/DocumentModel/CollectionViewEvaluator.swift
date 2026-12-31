import Foundation

/// Indices are meaningful only in the immutable revision supplied to evaluate.
/// A multi-choice row can occur in several groups with the same record identity.
public struct CollectionViewResult: Sendable {
    public struct Row: Identifiable, Sendable {
        public let id: UUID
        public let index: Int
    }

    public struct Group: Identifiable, Sendable {
        public let id: CollectionValue?
        public let rows: [Row]
    }

    public let fields: [CollectionField]
    public let groups: [Group]
    public let count: Int
    public let summaries: [UUID: CollectionSummary.Result]

    /// Apply saved board visibility before flattening memberships. Counts and summaries
    /// on the original evaluation keep their full saved-filter scope.
    public func visibleGroups(in view: CollectionSavedView) -> [Group] {
        guard view.layout == .kanban else { return groups }
        let hidden = view.configuration.docsHiddenLanes ?? []
        let hideUnassigned = view.configuration.docsHideUnassignedLane == true
        return groups.filter { group in
            if case .singleChoice(let id) = group.id { return !hidden.contains(id) }
            return !hideUnassigned
        }
    }
}

public enum CollectionViewEvaluator {
    private typealias Row = CollectionViewResult.Row
    private typealias Group = CollectionViewResult.Group

    /// A board keeps empty destinations and Unassigned available even when
    /// filters remove every row. Other layouts keep the exact 6C grouping rules.
    public static func evaluate(_ item: VeritasCollection, view: CollectionSavedView) throws -> CollectionViewResult {
        let result = try evaluate(item, configuration: view.configuration)
        guard view.layout == .kanban else { return result }
        let field = try view.boardField(in: item.fields)
        let existing = Dictionary(uniqueKeysWithValues: result.groups.map { ($0.id, $0) })
        var choices = field.choices
        switch view.configuration.docsGroupOrder {
        case .firstToLast:
            break
        case .lastToFirst:
            choices.reverse()
        case .manual:
            if let manual = view.configuration.docsManualLaneOrder, !manual.isEmpty {
                var remaining = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0) })
                let ordered = manual.compactMap { remaining.removeValue(forKey: $0) }
                choices = ordered + choices.filter { remaining[$0.id] != nil }
            }
        case nil:
            if view.configuration.grouping?.ascending == false { choices.reverse() }
        }
        var columns = try choices.map { option in
            try Task.checkCancellation()
            let key = CollectionValue.singleChoice(option.id)
            return existing[key] ?? Group(id: key, rows: [])
        }
        columns.append(existing[nil] ?? Group(id: nil, rows: []))
        return CollectionViewResult(fields: result.fields, groups: columns, count: result.count, summaries: result.summaries)
    }

    /// Evaluate a validated Collection snapshot. Do not load relations or change source order.
    public static func evaluate(_ item: VeritasCollection, configuration: CollectionViewConfiguration) throws
        -> CollectionViewResult {
        try Task.checkCancellation()
        try configuration.validate(fields: item.fields)
        let fields = configuration.presentation.ordered(item.fields).filter {
            !configuration.presentation.hidden.contains($0.id)
        }
        var ranks = [UUID: Int]()
        for field in item.fields {
            for (index, option) in field.choices.enumerated() { ranks[option.id] = index }
        }
        let predicates = configuration.filters.map(predicate)
        var rows = [Row]()
        for (index, record) in item.records.enumerated() {
            if index.isMultiple(of: 256) { try Task.checkCancellation() }
            let matches = predicates.isEmpty || (configuration.mode == .all
                ? predicates.allSatisfy { $0(record) } : predicates.contains { $0(record) })
            if matches { rows.append(Row(id: record.id, index: index)) }
        }

        var summaries = [UUID: CollectionSummary.Result]()
        for rule in configuration.summaries where !configuration.presentation.hidden.contains(rule.fieldID) {
            summaries[rule.fieldID] = try rule.calculate(item.records, matching: rows)
        }

        // Precompute comparison keys only for the filtered records and requested sorts.
        if !configuration.sorts.isEmpty {
            let keys = try rows.map { row in
                try Task.checkCancellation()
                return configuration.sorts.map { sort in
                    key(item.records[row.index].values[sort.fieldID], ranks: ranks)
                }
            }
            let order = try rows.indices.sorted { a, b in
                try Task.checkCancellation()
                for (i, sort) in configuration.sorts.enumerated() {
                    if let result = before(keys[a][i], keys[b][i], ascending: sort.ascending) { return result }
                }
                return rows[a].index < rows[b].index
            }
            rows = order.map { rows[$0] }
        }

        // A saved sort takes priority. Apply the default order once before
        // bucketing to avoid rescanning a 50k-row order for every distinct value.
        let laneGrouping = configuration.grouping.flatMap { grouping in
            item.fields.first { $0.id == grouping.fieldID }
        }?.supportsBoard == true
        if !laneGrouping, let order = configuration.rowOrder(for: nil) {
            rows = try positioned(rows, order: order)
        }
        guard let grouping = configuration.grouping else {
            return CollectionViewResult(fields: fields, groups: [Group(id: nil, rows: rows)], count: rows.count, summaries: summaries)
        }
        var buckets = [CollectionValue?: [Row]]()
        var groups = [CollectionValue?]()
        func append(_ row: Row, to value: CollectionValue?) {
            if buckets[value] == nil { groups.append(value) }
            buckets[value, default: []].append(row)
        }
        for row in rows {
            try Task.checkCancellation()
            let value = item.records[row.index].values[grouping.fieldID]
            if case .multipleChoice(let choices) = value {
                if choices.isEmpty { append(row, to: nil) }
                for choice in choices { append(row, to: .singleChoice(choice)) }
            } else {
                append(row, to: value)
            }
        }
        let keys = groups.map { key($0, ranks: ranks) }
        let ordered = try groups.indices.sorted { a, b in
            try Task.checkCancellation()
            return before(keys[a], keys[b], ascending: grouping.ascending) ?? (a < b)
        }
        let sections = try ordered.map { index -> Group in
            let group = groups[index]
            var members = buckets[group] ?? []
            if laneGrouping, let order = configuration.rowOrder(for: group) {
                members = try positioned(members, order: order)
            }
            return Group(id: group, rows: members)
        }
        return CollectionViewResult(fields: fields, groups: sections, count: rows.count, summaries: summaries)
    }

    private static func positioned(_ rows: [Row], order: [UUID]) throws -> [Row] {
        var remaining = [UUID: Row]()
        for row in rows {
            guard remaining.updateValue(row, forKey: row.id) == nil else {
                throw CollectionValidationError.duplicateID(row.id)
            }
        }
        var result = [Row]()
        result.reserveCapacity(rows.count)
        for (index, id) in order.enumerated() {
            if index.isMultiple(of: 256) { try Task.checkCancellation() }
            if let row = remaining.removeValue(forKey: id) { result.append(row) }
        }
        result.append(contentsOf: rows.filter { remaining[$0.id] != nil })
        return result
    }

    private static func predicate(_ rule: CollectionFilter) -> (CollectionRecord) -> Bool {
        let selected = Set(rule.choiceIDs)
        return { record in
            let raw = record.values[rule.fieldID]
            switch rule.operation {
            case .isBlank: return raw == nil
            case .isPresent: return raw != nil
            default: break
            }
            // Even negative comparisons require a value. An empty string is a value.
            guard let value = raw, let operand = rule.operand else { return false }
            switch value {
            case .text(let text), .url(let text):
                guard case .text(let needle) = operand else { return false }
                let source = text.lowercased(), part = needle.lowercased()
                switch rule.operation {
                case .equals: return source == part
                case .differs: return source != part
                case .contains: return source.contains(part)
                case .excludes: return !source.contains(part)
                case .startsWith: return source.hasPrefix(part)
                case .endsWith: return source.hasSuffix(part)
                default: return false
                }
            case .singleChoice(let id):
                let found = selected.contains(id)
                return rule.operation == .noneOf || rule.operation == .differs ? !found : found
            case .multipleChoice(let ids):
                switch rule.operation {
                case .allOf: return selected.isSubset(of: ids)
                case .noneOf: return selected.isDisjoint(with: ids)
                default: return !selected.isDisjoint(with: ids)
                }
            case .date, .number, .checkbox:
                let result = compare(value, operand)
                switch rule.operation {
                case .equals: return result == .orderedSame
                case .differs: return result != .orderedSame
                case .greater: return result == .orderedDescending
                case .greaterOrEqual: return result != .orderedAscending
                case .less: return result == .orderedAscending
                case .lessOrEqual: return result != .orderedDescending
                case .between:
                    guard let upper = rule.upper else { return false }
                    return result != .orderedAscending && compare(value, upper) != .orderedDescending
                default: return false
                }
            case .relation: return false
            }
        }
    }

    private enum Key: Equatable {
        case text(String), number(Double), choices([Int])
    }

    private static func key(_ value: CollectionValue?, ranks: [UUID: Int]) -> Key? {
        switch value {
        case .none, .relation: return nil
        case .text(let string), .url(let string): return .text(string.lowercased())
        case .number(let number): return .number(number)
        case .date(let y, let m, let d): return .number(Double(y * 10000 + m * 100 + d))
        case .checkbox(let checked): return .number(checked ? 1 : 0)
        case .singleChoice(let id): return .choices([ranks[id] ?? 0])
        case .multipleChoice(let ids): return .choices(ids.compactMap { ranks[$0] }.sorted())
        }
    }

    /// nil means a tie. Blanks stay last in either direction.
    private static func before(_ a: Key?, _ b: Key?, ascending: Bool) -> Bool? {
        if a == b { return nil }
        guard let a, let b else { return b == nil }
        let less: Bool
        switch (a, b) {
        case let (.text(x), .text(y)): less = x < y
        case let (.number(x), .number(y)): less = x < y
        case let (.choices(x), .choices(y)): less = x.lexicographicallyPrecedes(y)
        default: return nil
        }
        return ascending ? less : !less
    }

    // For validated scalar operands only. Calendar days never pass through a time zone.
    static func compare(_ a: CollectionValue, _ b: CollectionValue) -> ComparisonResult {
        guard let less = before(key(a, ranks: [:]), key(b, ranks: [:]), ascending: true) else { return .orderedSame }
        return less ? .orderedAscending : .orderedDescending
    }
}
