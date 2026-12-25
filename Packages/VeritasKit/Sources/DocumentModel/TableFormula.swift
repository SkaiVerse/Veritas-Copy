import Foundation

public struct TableAddress: Hashable, Sendable {
  public let row: Int
  public let col: Int

  public init(_ row: Int, _ col: Int) {
    self.row = row
    self.col = col
  }

  init?(_ name: String) {
    let letters = name.utf8.prefix { (65...90).contains($0) }
    let digits = name.utf8.dropFirst(letters.count)
    guard (1...6).contains(letters.count), digits.first != 48,
      digits.allSatisfy({ (48...57).contains($0) }),
      let n = Int(String(decoding: digits, as: UTF8.self)), (1...100_000_000).contains(n)
    else { return nil }
    self.init(n - 1, letters.reduce(0) { $0 * 26 + Int($1) - 64 } - 1)
  }

  public var name: String {
    guard row >= 0, col >= 0, row < Int.max, col < Int.max else { return "#REF!" }
    var n = col + 1
    var s = ""
    while n > 0 {
      n -= 1
      s = String(UnicodeScalar(65 + n % 26)!) + s
      n /= 26
    }
    return s + String(row + 1)
  }
}

public enum TableFormulaError: String, Error, Sendable {
  case unsupported = "#UNSUPPORTED!"
  case syntax = "#SYNTAX!"
  case reference = "#REF!"
  case name = "#NAME?"
  case cycle = "#CYCLE!"
  case zero = "#DIV/0!"
  case value = "#VALUE!"
  case limit = "#LIMIT!"
  case number = "#NUM!"

  public var explanation: String {
    switch self {
    case .unsupported: return "Unsupported spreadsheet formula or dependency"
    case .syntax: return "Check parentheses, separators and arguments"
    case .reference: return "Missing or invalid cell"
    case .name: return "Unknown name"
    case .cycle: return "Circular reference"
    case .zero: return "Division by zero"
    case .value: return "Incompatible value"
    case .limit: return "Calculation limit reached"
    case .number: return "Invalid numeric result"
    }
  }
}

public enum TableValue: Equatable, Sendable {
  case number(Double)
  case text(String)
  case pageTitle(String) // Literal text even when the title looks numeric.
  case boolean(Bool)
  case error(TableFormulaError)

  public var display: String {
    switch self {
    case .number(let n): return n == 0 ? "0" : String(format: "%.15g", n)
    case .text(let s), .pageTitle(let s): return s
    case .boolean(let b): return b ? "TRUE" : "FALSE"
    case .error(let e): return e.rawValue
    }
  }

  public var numeric: Double? {
    switch self {
    case .number(let n): return n
    case .text(let s):
      let raw = s.trimmingCharacters(in: .whitespacesAndNewlines)
      guard raw.utf8.allSatisfy({ (48...57).contains($0) || [43, 45, 46].contains($0) }),
        let n = Double(raw), n.isFinite
      else { return nil }
      return n
    default: return nil
    }
  }

  func numberValue() throws -> Double {
    if case .text("") = self { return 0 }
    guard let n = numeric else { throw TableFormulaError.value }
    return n
  }

  static func finite(_ n: Double) throws -> Self {
    guard n.isFinite else { throw TableFormulaError.number }
    return .number(n)
  }

  static func binary(_ op: String, _ a: Self, _ b: Self) throws -> Self {
    if op == "&" {
      let joined = a.display + b.display
      guard joined.utf8.count <= 8192 else { throw TableFormulaError.limit }
      return .text(joined)
    }
    if ["=", "<>", ">", "<", ">=", "<="].contains(op) {
      let order: ComparisonResult
      if let x = a.numeric, let y = b.numeric {
        order = x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
      } else {
        order = a.display.caseInsensitiveCompare(b.display)
      }
      switch op {
      case "=": return .boolean(order == .orderedSame)
      case "<>": return .boolean(order != .orderedSame)
      case "<": return .boolean(order == .orderedAscending)
      case ">": return .boolean(order == .orderedDescending)
      case "<=": return .boolean(order != .orderedDescending)
      default: return .boolean(order != .orderedAscending)
      }
    }
    let x = try a.numberValue()
    let y = try b.numberValue()
    switch op {
    case "+": return try finite(x + y)
    case "-": return try finite(x - y)
    case "*": return try finite(x * y)
    case "/":
      guard y != 0 else { throw TableFormulaError.zero }
      return try finite(x / y)
    case "^": return try finite(pow(x, y))
    default: throw TableFormulaError.syntax
    }
  }

  public static var formulaConstants: Set<String> { Set(constants.keys) }

  static let constants = [
    "PI": Double.pi, "E": exp(1.0), "LN2": log(2.0), "LN10": log(10.0),
    "LOG2E": 1 / log(2.0), "LOG10E": 1 / log(10.0),
    "SQRT1_2": sqrt(0.5), "SQRT2": sqrt(2.0),
  ]

  static func call(_ name: String, _ args: [[Self]]) throws -> Self {
    if let n = constants[name] {
      guard args.isEmpty else { throw TableFormulaError.syntax }
      return .number(n)
    }
    if ["ABS", "INT", "SIGN", "ROUND"].contains(name) {
      guard args.count == 1 || (name == "ROUND" && args.count == 2),
        args.allSatisfy({ $0.count == 1 })
      else { throw TableFormulaError.syntax }
      let x = try args[0][0].numberValue()
      switch name {
      case "ABS": return .number(abs(x))
      case "INT": return .number(floor(x))
      case "SIGN": return .number(x == 0 ? 0 : (x < 0 ? -1 : 1))
      default:
        let places = args.count == 2 ? try args[1][0].numberValue() : 0
        guard abs(places) <= 15, places.rounded() == places else { throw TableFormulaError.number }
        let scale = pow(10.0, places)
        return try finite((x * scale).rounded() / scale)
      }
    }
    guard !args.isEmpty else { throw TableFormulaError.name }
    let values = args.flatMap { $0 }
    let numbers = values.compactMap(\.numeric)
    switch name {
    case "COUNTA": return .number(Double(values.filter { $0 != .text("") }.count))
    case "COUNT": return .number(Double(numbers.count))
    case "SUM": return try finite(numbers.reduce(0, +))
    case "PRODUCT": return try finite(numbers.reduce(1, *))
    case "AVERAGE":
      guard !numbers.isEmpty else { throw TableFormulaError.zero }
      return try finite(numbers.reduce(0, +) / Double(numbers.count))
    case "MIN", "MAX", "MEDIAN", "MODE":
      guard !numbers.isEmpty else { throw TableFormulaError.value }
      let sorted = numbers.sorted()
      if name == "MIN" { return .number(sorted[0]) }
      if name == "MAX" { return .number(sorted[sorted.count - 1]) }
      if name == "MEDIAN" {
        let i = sorted.count / 2
        return .number(sorted.count % 2 == 1 ? sorted[i] : sorted[i - 1] / 2 + sorted[i] / 2)
      }
      var longest = 1
      var run = 0
      var previous: Double?
      var best: Double?
      for n in sorted {
        run = previous == n ? run + 1 : 1
        if run > longest {
          longest = run
          best = n
        }
        previous = n
      }
      guard let n = best else { throw TableFormulaError.value }
      return .number(n)
    default: throw TableFormulaError.name
    }
  }
}

// Lexer keeps source spans so structural edits never rewrite strings or function names.
struct FormulaToken {
  let raw: String
  let span: Range<Int>
  var key: String { raw.uppercased() }

  static func scan(_ source: String) throws -> [Self] {
    guard source.first == "=" else { throw TableFormulaError.syntax }
    guard source.utf8.count <= 4096 else { throw TableFormulaError.limit }
    let chars = Array(source)
    var i = 1
    var tokens = [Self]()
    while i < chars.count {
      let start = i
      let ch = chars[i]
      i += 1
      if ch.isWhitespace { continue }
      if ch == "\"" {
        while true {
          guard i < chars.count else { throw TableFormulaError.syntax }
          i += 1
          if chars[i - 1] == "\"" {
            if i == chars.count || chars[i] != "\"" { break }
            i += 1
          }
        }
      } else if ch.isLetter || ch == "_" {
        while i < chars.count && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") {
          i += 1
        }
      } else if ch.isNumber || ch == "." {
        while i < chars.count && (chars[i].isNumber || chars[i] == ".") { i += 1 }
      } else if ch == "#", chars[start...].starts(with: "#REF!") {
        i = start + 5
      } else if i < chars.count && ["<>", "<=", ">="].contains(String(chars[start...i])) {
        i += 1
      }
      tokens.append(Self(raw: String(chars[start..<i]), span: start..<i))
      guard tokens.count <= 512 else { throw TableFormulaError.limit }
    }
    return tokens
  }
}

enum FormulaStep {
  case literal(TableValue)
  case cell(TableAddress)
  case range(TableAddress, TableAddress)
  case direction(String)
  case unary(String)
  case binary(String)
  case call(String, Int)
}

/// Compile to a flat program so a long chain of additions doesn't consume the call stack.
struct FormulaParser {
  let tokens: [FormulaToken]
  private var index = 0
  private var steps = [FormulaStep]()
  private var next: String { index < tokens.count ? tokens[index].key : "" }
  private static let precedence = [
    "=": 1, "<>": 1, "<": 1, ">": 1, "<=": 1, ">=": 1, "&": 2,
    "+": 3, "-": 3, "*": 4, "/": 4, "^": 5,
  ]

  init(_ source: String) throws {
    tokens = try FormulaToken.scan(source)
  }

  mutating func compile() throws -> [FormulaStep] {
    try expression(1, 0)
    guard index == tokens.count else { throw TableFormulaError.syntax }
    return steps
  }

  private mutating func expression(_ minimum: Int, _ depth: Int) throws {
    guard depth < 32 else { throw TableFormulaError.limit }
    guard index < tokens.count else { throw TableFormulaError.syntax }
    let raw = tokens[index].raw
    let key = next
    index += 1
    if key == "(" {
      try expression(1, depth + 1)
      guard next == ")" else { throw TableFormulaError.syntax }
      index += 1
    } else if key == "-" || key == "+" {
      try expression(5, depth + 1)
      steps.append(.unary(key))
    } else if key == "#REF!" {
      throw TableFormulaError.reference
    } else if raw.first == "\"" {
      steps.append(
        .literal(
          .text(String(raw.dropFirst().dropLast()).replacingOccurrences(of: "\"\"", with: "\""))))
    } else if raw.first?.isNumber == true || raw.first == "." {
      guard let n = Double(raw) else { throw TableFormulaError.syntax }
      steps.append(.literal(try .finite(n)))
    } else if key == "TRUE" || key == "FALSE" {
      steps.append(.literal(.boolean(key == "TRUE")))
    } else if next == "(" && raw.first?.isLetter == true {
      index += 1
      var count = 0
      if next != ")" {
        while true {
          try expression(1, depth + 1)
          count += 1
          if next != "," { break }
          index += 1
        }
      }
      guard next == ")" else { throw TableFormulaError.syntax }
      index += 1
      steps.append(.call(key, count))
    } else if ["ABOVE", "BELOW", "LEFT", "RIGHT"].contains(key) {
      steps.append(.direction(key))
    } else if let a = TableAddress(key) {
      if next == ":" {
        index += 1
        guard let b = TableAddress(next) else { throw TableFormulaError.reference }
        index += 1
        steps.append(.range(a, b))
      } else {
        steps.append(.cell(a))
      }
    } else {
      throw TableFormulaError.name
    }

    while let priority = Self.precedence[next], priority >= minimum {
      let op = next
      index += 1
      try expression(priority + (op == "^" ? 0 : 1), depth + 1)
      steps.append(.binary(op))
    }
  }
}
