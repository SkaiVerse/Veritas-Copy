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

/// Observe the focused title input without replacing SwiftUI's text field,
/// delegate, line wrapping, native undo manager or keyboard.
@MainActor
final class DocsTitleEmojiSession: ObservableObject {
    @Published private(set) var menu: DocsEmojiMenu?
    private weak var input: (UIView & UITextInput)?
    private weak var anchor: UIView?
    private var original = ""

    private func state(_ view: UIView & UITextInput, in marker: UIView) -> (String, DocsEmoji.Token)? {
        guard view.isFirstResponder, let window = marker.window, window === view.window,
              marker.convert(marker.bounds, to: window).intersects(view.convert(view.bounds, to: window)),
              view.markedTextRange == nil, let selected = view.selectedTextRange, selected.isEmpty,
              let full = view.textRange(from: view.beginningOfDocument, to: view.endOfDocument),
              let text = view.text(in: full) else { return nil }
        let caret = view.offset(from: view.beginningOfDocument, to: selected.start)
        guard let token = DocsEmoji.token(text as NSString, selection: NSRange(location: caret, length: 0),
                                          marked: false) else { return nil }
        return (text, token)
    }

    func changed(_ view: UIView & UITextInput, in marker: UIView, owner: UUID, revision: Int, route: DocsPageRoute) {
        guard let (text, token) = state(view, in: marker) else { clear(); return }
        let choices = DocsEmoji.choices(token.key)
        guard !choices.isEmpty else { clear(); return }
        original = text
        input = view
        anchor = marker
        menu = DocsEmojiMenu(owner: owner, revision: revision, route: route, edit: 0, token: token, choices: choices)
    }

    func selectionChanged(_ view: UIView & UITextInput) {
        guard input === view, let anchor, let menu else { return }
        guard let (text, token) = state(view, in: anchor),
              text.utf16.elementsEqual(original.utf16), token == menu.token else { clear(); return }
    }

    func clear() {
        if menu != nil { menu = nil }
        original = ""
        input = nil
        anchor = nil
    }

    func move(_ delta: Int) { menu?.move(delta) }

    @discardableResult
    func choose(_ id: UUID, glyph: String?, title: String, owner: UUID, revision: Int, route: DocsPageRoute) -> Bool {
        guard let menu, menu.id == id else { return false }
        guard let glyph, menu.choices.contains(where: { $0.glyph == glyph }),
              owner == menu.owner, revision == menu.revision, route == menu.route,
              let input, let anchor, let (text, token) = state(input, in: anchor),
              token == menu.token, original.utf16.elementsEqual(title.utf16), text.utf16.elementsEqual(title.utf16),
              let start = input.position(from: input.beginningOfDocument, offset: token.range.location),
              let end = input.position(from: start, offset: token.range.length),
              let range = input.textRange(from: start, to: end), input.text(in: range) == token.raw else {
            clear()
            return false
        }
        clear()
        input.selectedTextRange = range
        input.insertText(glyph)
        return true
    }
}

struct DocsTitleEmojiObserver: UIViewRepresentable {
    let session: DocsTitleEmojiSession
    let owner: UUID
    let revision: Int
    let route: DocsPageRoute

    final class Marker: UIView {
        var configuration: DocsTitleEmojiObserver?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            let center = NotificationCenter.default
            for name in [UITextField.textDidChangeNotification, UITextView.textDidChangeNotification] {
                center.addObserver(self, selector: #selector(change(_:)), name: name, object: nil)
            }
            for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
                center.addObserver(self, selector: #selector(selection(_:)), name: name, object: nil)
            }
        }

        required init?(coder: NSCoder) { nil }

        @objc private func change(_ event: Notification) {
            guard let view = event.object as? (UIView & UITextInput), view.isFirstResponder,
                  let configuration else { return }
            configuration.session.changed(view, in: self, owner: configuration.owner,
                                          revision: configuration.revision, route: configuration.route)
        }

        @objc private func selection(_ event: Notification) {
            guard let view = event.object as? (UIView & UITextInput) else { return }
            configuration?.session.selectionChanged(view)
        }
    }

    func makeUIView(context: Context) -> Marker { Marker(frame: .zero) }
    func updateUIView(_ marker: Marker, context: Context) { marker.configuration = self }
    static func dismantleUIView(_ marker: Marker, coordinator: ()) {
        marker.configuration = nil
        NotificationCenter.default.removeObserver(marker)
    }
}
