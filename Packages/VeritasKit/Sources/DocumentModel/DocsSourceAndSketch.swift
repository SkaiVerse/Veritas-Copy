import Foundation

/// Single-page Sketch background option inside modern Docs (`!classicToolbars`). Craft V41.
/// Distinct from Veritas's unbounded native Whiteboard (`TextBoardViews`).
public enum DocsSketchBackground: String, Codable, CaseIterable, Sendable {
    case blank
    case grid
    case lined
    case dark

    public var label: String {
        switch self {
        case .blank: return "Blank"
        case .grid: return "Grid"
        case .lined: return "Lined"
        case .dark: return "Dark"
        }
    }
}

/// Bounded single-page Sketch stored separately from unbounded Whiteboards (8M.6, V41).
/// `drawingFilename` ends in `Filename` so `VeritasLibraryStore.collectAssetNames` automatically preserves it.
public struct DocsSketchObject: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var drawingFilename: String
    public var canvasWidth: Double
    public var canvasHeight: Double
    public var background: DocsSketchBackground
    public var createdAt: Date
    public var modifiedAt: Date
    public var blockID: UUID?

    public init(
        id: UUID = UUID(),
        title: String = "Sketch",
        drawingFilename: String,
        canvasWidth: Double = 768,
        canvasHeight: Double = 512,
        background: DocsSketchBackground = .blank,
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        blockID: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.drawingFilename = drawingFilename
        self.canvasWidth = max(200, min(2048, canvasWidth))
        self.canvasHeight = max(160, min(2048, canvasHeight))
        self.background = background
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.blockID = blockID
    }

    enum CodingKeys: String, CodingKey {
        case id, title, drawingFilename, canvasWidth, canvasHeight, background, createdAt, modifiedAt, blockID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Sketch"
        drawingFilename = try c.decode(String.self, forKey: .drawingFilename)
        canvasWidth = max(200, min(2048, try c.decodeIfPresent(Double.self, forKey: .canvasWidth) ?? 768))
        canvasHeight = max(160, min(2048, try c.decodeIfPresent(Double.self, forKey: .canvasHeight) ?? 512))
        background = try c.decodeIfPresent(DocsSketchBackground.self, forKey: .background) ?? .blank
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        modifiedAt = try c.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? Date()
        blockID = try c.decodeIfPresent(UUID.self, forKey: .blockID)
    }
}

/// Template gallery categories for modern Docs (`!classicToolbars`). Craft V52.
public enum DocsTemplateCategory: String, CaseIterable, Sendable {
    case planning = "Planning"
    case study = "Study & Notes"
    case finance = "Trackers"
}

/// Pure Foundation descriptor for searchable built-in Docs templates.
public struct DocsTemplateCardDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let category: DocsTemplateCategory
    public let summary: String
    public let previewLines: [String]
    public let accentHex: String
    public let includesTable: Bool

    public init(
        id: String,
        title: String,
        category: DocsTemplateCategory,
        summary: String,
        previewLines: [String],
        accentHex: String,
        includesTable: Bool = false
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.summary = summary
        self.previewLines = previewLines
        self.accentHex = accentHex
        self.includesTable = includesTable
    }

    public static let builtIns: [DocsTemplateCardDescriptor] = [
        DocsTemplateCardDescriptor(
            id: "lab-report",
            title: "Lab Report",
            category: .study,
            summary: "Test a hypothesis, log measurements with units and explain the evidence.",
            previewLines: ["Question and prediction", "Method", "Results"],
            accentHex: "#2E6BE6",
            includesTable: true
        ),
        DocsTemplateCardDescriptor(
            id: "revision-schedule",
            title: "Revision Schedule",
            category: .study,
            summary: "Plan a study week, test recall and revisit missed questions.",
            previewLines: ["Seven-day plan", "Recall without notes", "Review"],
            accentHex: "#1F8A70",
            includesTable: true
        ),
        DocsTemplateCardDescriptor(
            id: "expense-tracker",
            title: "Expense Tracker",
            category: .finance,
            summary: "Compare planned and actual costs with live totals and a remaining balance.",
            previewLines: ["Category · Planned · Actual", "Total and balance", "Close the period"],
            accentHex: "#C77D20",
            includesTable: true
        ),
        DocsTemplateCardDescriptor(
            id: "meeting-notes",
            title: "Meeting Notes",
            category: .planning,
            summary: "Turn the discussion into decisions, owners and review dates.",
            previewLines: ["Agenda", "Decision log", "Action items"],
            accentHex: "#7A5AF8",
            includesTable: true
        ),
        DocsTemplateCardDescriptor(
            id: "weekly-review",
            title: "Weekly Review",
            category: .planning,
            summary: "Connect wins and lessons to a concrete plan for next week.",
            previewLines: ["Wins", "Open loops", "Next week"],
            accentHex: "#E05263",
            includesTable: true
        ),
        DocsTemplateCardDescriptor(
            id: "reading-log",
            title: "Reading Log",
            category: .study,
            summary: "Trace an idea back to a passage and test your interpretation.",
            previewLines: ["Source and summary", "Key quotes", "Questions"],
            accentHex: "#3C8DAD",
            includesTable: true
        ),
        DocsTemplateCardDescriptor(
            id: "daily-plan",
            title: "Daily Plan",
            category: .planning,
            summary: "Plan a day around a single outcome and two concrete actions.",
            previewLines: ["One outcome", "Time blocks", "Close the day"],
            accentHex: "#337D92",
            includesTable: true
        ),
        DocsTemplateCardDescriptor(
            id: "project-tracker",
            title: "Project Tracker",
            category: .planning,
            summary: "Track milestones, owners and blockers through a project handoff.",
            previewLines: ["Outcome", "Milestones", "Sign-off"],
            accentHex: "#4A68B1",
            includesTable: true
        ),
        DocsTemplateCardDescriptor(
            id: "trip-planner",
            title: "Trip Planner",
            category: .planning,
            summary: "Build a trip itinerary with connections, alternatives and a packing list.",
            previewLines: ["Route", "Connections", "Before leaving"],
            accentHex: "#087875",
            includesTable: true
        ),
        DocsTemplateCardDescriptor(
            id: "portfolio",
            title: "Portfolio",
            category: .study,
            summary: "Build a portfolio case study from a brief, evidence and a result.",
            previewLines: ["Brief", "Work samples", "Outcome"],
            accentHex: "#995649",
            includesTable: true
        ),
        DocsTemplateCardDescriptor(
            id: "household-list",
            title: "Household List",
            category: .planning,
            summary: "Organize household supplies, quantities and shared responsibilities.",
            previewLines: ["Supplies", "Errands", "Restock"],
            accentHex: "#946424",
            includesTable: true
        ),
        DocsTemplateCardDescriptor(
            id: "personal-journal",
            title: "Personal Journal",
            category: .study,
            summary: "Record one moment, reflect on it and leave a note for tomorrow.",
            previewLines: ["A moment", "What changed", "Tomorrow"],
            accentHex: "#98526B"
        )
    ]

    public static func filter(_ items: [DocsTemplateCardDescriptor], query: String) -> [DocsTemplateCardDescriptor] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.title.lowercased().contains(q) ||
            $0.summary.lowercased().contains(q) ||
            $0.category.rawValue.lowercased().contains(q)
        }
    }
}
