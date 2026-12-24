import Foundation

public struct CollectionSummary: Hashable, Codable, Sendable {
    public enum Scope: String, Codable, Sendable { case visible, all }
    public enum Operation: String, Codable, Sendable {
        case total, populated, empty, unique, emptyPercent, populatedPercent
        case sum, mean, median, minimum, maximum, spread
        case earliest, latest, days, months
        case checked, unchecked, checkedPercent, uncheckedPercent

        public static func available(for kind: CollectionField.Kind) -> [Self] {
            let common: [Self] = [.total, .populated, .empty, .unique, .emptyPercent, .populatedPercent]
            switch kind {
            case .number: return common + [.sum, .mean, .median, .minimum, .maximum, .spread]
            case .date: return common + [.earliest, .latest, .days, .months]
            case .checkbox: return common + [.checked, .unchecked, .checkedPercent, .uncheckedPercent]
            default: return common
            }
        }
    }

    public var fieldID: UUID
    public var operation: Operation
    public var scope: Scope
    public init(_ fieldID: UUID, _ operation: Operation, scope: Scope = .visible) {
        self.fieldID = fieldID
        self.operation = operation
        self.scope = scope
    }

    public enum Result: Equatable, Sendable {
        case count(Int), number(Double), fraction(Double), day(CollectionValue), unavailable
    }

    /// The caller supplies validated records before grouping. Even a record in
    /// several lanes contributes once. Only median needs a sortable buffer.
    func calculate(_ records: [CollectionRecord], matching: [CollectionViewResult.Row]) throws -> Result {
        let total = scope == .all ? records.count : matching.count
        if operation == .total { return .count(total) }
        var populated = 0, checked = 0
        var unique = Set<CollectionValue>()
        var numbers = [Double]()
        var low = Double.infinity, high = -Double.infinity
        var first: Day?, last: Day?
        var sum = 0.0, correction = 0.0
        for i in 0..<total {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            let record = records[scope == .all ? i : matching[i].index]
            guard let value = record.values[fieldID] else { continue }
            populated += 1
            switch operation {
            case .unique:
                unique.insert(value.canonicalMembership)
            case .checked, .unchecked, .checkedPercent, .uncheckedPercent:
                if case .checkbox(true) = value { checked += 1 }
            case .earliest, .latest, .months, .days:
                guard case let .date(y, m, d) = value else { return .unavailable }
                let date = Day(year: y, month: m, day: d)
                if first == nil || date.ordinal < first!.ordinal { first = date }
                if last == nil || date.ordinal > last!.ordinal { last = date }
            case .sum, .mean, .median, .minimum, .maximum, .spread:
                guard case let .number(n) = value, n.isFinite else { return .unavailable }
                low = min(low, n)
                high = max(high, n)
                if operation == .median { numbers.append(n) }
                if operation == .sum || operation == .mean {
                    let next = sum + n
                    correction += abs(sum) >= abs(n) ? (sum - next) + n : (n - next) + sum
                    sum = next
                }
            default: break
            }
        }

        func fraction(_ n: Int) -> Result {
            total > 0 ? .fraction(Double(n) / Double(total)) : .unavailable
        }
        func finite(_ value: Double) -> Result { value.isFinite ? .number(value) : .unavailable }
        switch operation {
        case .total: return .count(total)
        case .empty: return .count(total - populated)
        case .populated: return .count(populated)
        case .unique: return .count(unique.count)
        case .emptyPercent: return fraction(total - populated)
        case .populatedPercent: return fraction(populated)
        case .checked: return .count(checked)
        case .unchecked: return .count(populated - checked)
        case .checkedPercent: return fraction(checked)
        case .uncheckedPercent: return fraction(populated - checked)
        case .sum, .mean:
            if populated == 0 { return operation == .sum ? .number(0) : .unavailable }
            let divisor = operation == .mean ? Double(populated) : 1
            let result = sum + correction
            if result.isFinite { return finite(result / divisor) }
            // An intermediate sum can overflow even when the mean or final sum fits.
            let scale = max(abs(low), abs(high))
            var scaled = 0.0
            for i in 0..<total {
                if i.isMultiple(of: 256) { try Task.checkCancellation() }
                if case .number(let n) = records[scope == .all ? i : matching[i].index].values[fieldID] {
                    scaled += n / scale
                }
            }
            return finite((scaled / divisor) * scale)
        case .minimum: return finite(low)
        case .maximum: return finite(high)
        case .spread: return finite(high - low)
        case .median:
            guard populated > 0 else { return .unavailable }
            try numbers.sort { a, b in
                try Task.checkCancellation()
                return a < b
            }
            let a = numbers[(populated - 1) / 2], b = numbers[populated / 2]
            return finite((a + b).isFinite ? (a + b) / 2 : a / 2 + b / 2)
        case .earliest, .latest, .days, .months:
            guard let first, let last else { return .unavailable }
            if operation == .days { return .count(last.ordinal - first.ordinal) }
            if operation == .months {
                let months = (last.year - first.year) * 12 + last.month - first.month
                return .count(months - (last.day < first.day ? 1 : 0))
            }
            let date = operation == .earliest ? first : last
            return .day(.date(year: date.year, month: date.month, day: date.day))
        }
    }

    /// March-based proleptic Gregorian day number. No local clock or calendar cutover.
    private struct Day {
        let year: Int, month: Int, day: Int
        var ordinal: Int {
            let y = month <= 2 ? year - 1 : year
            let m = month <= 2 ? month + 9 : month - 3
            return 365 * y + y / 4 - y / 100 + y / 400 + (153 * m + 2) / 5 + day
        }
    }
}

private extension CollectionValue {
    var canonicalMembership: Self {
        switch self {
        case .multipleChoice(let ids):
            return .multipleChoice(ids.sorted { $0.uuidString < $1.uuidString })
        case .relation(let targets):
            return .relation(targets.sorted {
                if $0.collectionID == $1.collectionID { return $0.recordID.uuidString < $1.recordID.uuidString }
                return $0.collectionID.uuidString < $1.collectionID.uuidString
            })
        default: return self
        }
    }
}
