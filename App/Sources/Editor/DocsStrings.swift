import Foundation

/// For fixed Docs interface copy only. Keep titles, commands and saved identifiers verbatim.
enum DocsStrings {
    static func label(_ key: String, bundle: Bundle = .main) -> String {
        bundle.localizedString(forKey: key, value: key, table: "Docs")
    }
}
