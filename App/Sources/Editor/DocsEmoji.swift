import SwiftUI
import UIKit
import DocumentModel

/// Shortcodes are a typing aid only. The chosen grapheme is ordinary text.
enum DocsEmoji {
    struct Choice: Identifiable, Equatable {
        let glyph: String
        let code: String
        var id: String { glyph }
    }

    private static let entries: [Choice] = {
        let aliases = [
            "😀 grinning grin_face", "😃 smiley", "😄 smile", "😁 grin", "😂 joy tears_of_joy",
            "🥲 smiling_face_with_tear", "🤣 rofl", "😅 sweat_smile", "😊 blush", "😉 wink",
            "😍 heart_eyes", "🥰 smiling_face_with_hearts", "😘 kissing_heart", "😎 sunglasses",
            "😭 sob", "😢 cry", "😭 crying_face", "😆 laughing", "😬 grimacing", "🤔 thinking",
            "😉 winking_face", "😜 stuck_out_tongue_winking_eye", "🙃 upside_down_face",
            "❤️ heart red_heart love", "💕 two_hearts", "🧡 orange_heart", "👍 thumbsup thumbs_up +1",
            "👎 thumbsdown thumbs_down -1", "👋 wave", "🙏 pray thanks", "👏 clap", "🙌 raised_hands",
            "💪 muscle", "👌 ok_hand", "🤝 handshake", "🤞 crossed_fingers", "🫶 heart_hands",
            "✅ white_check_mark check done", "✔️ heavy_check_mark", "❌ x cross", "⚠️ warning",
            "🔥 fire", "🎉 tada party", "🥳 partying_face", "💯 100", "⭐ star", "✨ sparkles",
            "🚀 rocket", "💡 bulb idea", "📌 pushpin pin", "📅 date calendar", "📝 memo note",
            "📚 books", "🎯 dart target", "📈 chart_with_upwards_trend", "☕ coffee",
            "❤️‍🔥 heart_on_fire", "👩‍💻 woman_technologist", "👨‍💻 man_technologist",
            "🧑‍💻 technologist", "🏳️‍🌈 rainbow_flag", "👨‍👩‍👧‍👦 family_man_woman_girl_boy"
        ]
        var pairs = [Choice]()
        for line in aliases {
            let parts = line.split(separator: " ")
            for code in parts.dropFirst() {
                pairs.append(Choice(glyph: String(parts[0]), code: String(code)))
            }
        }
        for glyph in DocsCardEmoji.catalogue {
            guard let name = glyph.unicodeScalars.first?.properties.name else { continue }
            let code = name.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "_")
            pairs.append(Choice(glyph: glyph, code: code))
        }
        return pairs
    }()

    static func choices(_ key: String) -> [Choice] {
        guard !key.isEmpty else { return [] }
        var exact = [Choice](), prefix = [Choice](), other = [Choice]()
        for entry in entries {
            if entry.code == key { exact.append(entry) }
            else if entry.code.hasPrefix(key) { prefix.append(entry) }
            else if key.count >= 2 && entry.code.contains(key) { other.append(entry) }
        }
        var seen = Set<String>()
        return (exact + prefix + other).filter {
            seen.insert($0.glyph.replacingOccurrences(of: "\u{FE0F}", with: "")).inserted
        }
    }

    struct Token: Equatable {
        let range: NSRange
        let raw: String
        let key: String
    }

    static func token(_ text: NSString, selection: NSRange, marked: Bool) -> Token? {
        let end = selection.location
        guard !marked, selection.length == 0, end >= 2, end <= text.length,
              DocsTextBoundaries.complete(selection, in: text) else { return nil }
        func valid(_ unit: unichar) -> Bool {
            (65...90).contains(unit) || (97...122).contains(unit) || (48...57).contains(unit) ||
                unit == 95 || unit == 43 || unit == 45
        }
        let closed = text.character(at: end - 1) == 58
        let last = closed ? end - 1 : end
        var begin = last
        while begin > 0 && last - begin < 64 && valid(text.character(at: begin - 1)) { begin -= 1 }
        guard begin < last, begin > 0, text.character(at: begin - 1) == 58 else { return nil }
        let start = begin - 1
        if start > 0 {
            let previous = text.substring(with: text.rangeOfComposedCharacterSequence(at: start - 1))
            guard previous.first?.isWhitespace == true || ["(", "[", "{", "“", "\""].contains(previous) else { return nil }
        }
        guard end == text.length || (!valid(text.character(at: end)) && text.character(at: end) != 58) else { return nil }
        let range = NSRange(location: start, length: end - start)
        guard DocsTextBoundaries.complete(range, in: text) else { return nil }
        let code = text.substring(with: NSRange(location: begin, length: last - begin)).lowercased()
        return Token(range: range, raw: text.substring(with: range), key: code)
    }
}

struct DocsEmojiMenu: Identifiable {
    let id = UUID()
    let owner: UUID
    let revision: Int
    let route: DocsPageRoute
    let edit: Int
    let token: DocsEmoji.Token
    let choices: [DocsEmoji.Choice]
    var selected: Int? = nil

    var highlighted: String? {
        guard let selected, choices.indices.contains(selected) else { return nil }
        return choices[selected].glyph
    }

    mutating func move(_ delta: Int) {
        guard !choices.isEmpty else { return }
        let start = selected ?? (delta > 0 ? -1 : 0)
        selected = (start + delta + choices.count) % choices.count
    }
}

struct DocsEmojiStrip: View {
    let menu: DocsEmojiMenu
    let choose: (String?) -> Void
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 54

    var body: some View {
        HStack(spacing: 4) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 4) {
                        ForEach(menu.choices) { item in
                            let selected = menu.highlighted == item.glyph
                            Button { choose(item.glyph) } label: {
                                HStack(spacing: 6) {
                                    Text(item.glyph).font(.title2)
                                    Text(verbatim: ":" + item.code + ":").font(.caption).lineLimit(1)
                                }
                                .padding(.horizontal, 10).frame(minHeight: 44)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                                .overlay {
                                    if selected { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2) }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .id(item.id)
                        }
                    }
                }
                .onChange(of: menu.highlighted) { _, item in
                    if let item { proxy.scrollTo(item, anchor: .center) }
                }
            }
            .frame(height: height)
            .id(menu.id)
            Button { choose(nil) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close emoji suggestions")
        }
        .padding(.leading, 12).padding(.vertical, 6)
        .frame(maxWidth: 760)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 10).padding(.vertical, 6)
        .accessibilityAction(.escape) { choose(nil) }
    }
}
