import XCTest
import Foundation
@testable import Veritas

final class DocsLocalizationTests: XCTestCase {
    func testCompiledDocsCatalogAndMissingKeyFallback() throws {
        let app = Bundle.main
        let expected = ["de": "Aufgaben", "es": "Tareas", "fr": "Tâches", "hu": "Feladatok",
                        "it": "Attività", "ja": "タスク", "ko": "할 일", "pl": "Zadania",
                        "pt-BR": "Tarefas", "vi": "Công việc", "zh-Hans": "任务", "zh-Hant": "任務"]
        for (language, title) in expected {
            let url = try XCTUnwrap(app.url(forResource: language, withExtension: "lproj"), language)
            let bundle = try XCTUnwrap(Bundle(url: url))
            XCTAssertEqual(DocsStrings.label("Tasks", bundle: bundle), title, language)
            XCTAssertEqual(DocsStrings.label("Missing example", bundle: bundle), "Missing example")
        }
    }
}
