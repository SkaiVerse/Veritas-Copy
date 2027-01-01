import SwiftUI
import UIKit
import PhotosUI
import DocumentModel

struct DocsCardRequest: Identifiable {
    let row: DocsPageRow
    let session: DocsBlockSession
    var id: UUID { session.id }
}

enum DocsCardEmoji {
    static func replacing(_ source: String, slot: Int, with value: Character?) -> String {
        var items = Array(source)
        // Keep the additional slots in older six-character cards until edited.
        guard slot >= 0, slot < max(4, items.count) else { return source }
        if let value {
            if slot < items.count { items[slot] = value }
            else { items.append(value) }
        } else if slot < items.count {
            items.remove(at: slot)
        }
        return String(items)
    }

    static let catalogue: [String] = {
        let common = "😀😃😄😁😆😅😂🤣😊😇🙂🙃😉🥳😍🤩😎🤓🤯🚀🔥🚗💡⭐️❤️📚🎯🌱🥇✅📌"
        var items = common.map { String($0) }
        var seen = Set(items)
        for range in [0x1F600...0x1F64F, 0x1F300...0x1F5FF, 0x1F680...0x1F6FF,
                      0x1F900...0x1FAFF, 0x2600...0x27BF] {
            for code in range {
                guard let scalar = Unicode.Scalar(code), scalar.properties.isEmojiPresentation,
                      !scalar.properties.isEmojiModifier else { continue }
                let item = String(scalar)
                if seen.insert(item).inserted { items.append(item) }
            }
        }
        return items
    }()

    static func choices(_ query: String) -> [String] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return catalogue }
        return catalogue.filter { value in
            value.contains(key) || value.unicodeScalars.first?.properties.name?.localizedCaseInsensitiveContains(key) == true
        }
    }
}

private struct DocsCardEmojiPicker: View {
    @Binding var value: String
    @State private var slot = 0
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Select Emojis").font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44) }
                    .accessibilityLabel("Close emoji picker")
            }
            TextField("Search", text: $query).textFieldStyle(.roundedBorder)
            Text("CARD EMOJI").font(.caption).foregroundStyle(.secondary)
            let items = Array(value)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(0..<max(4, items.count), id: \.self) { i in
                    Button { slot = i } label: {
                        Text(i < items.count ? String(items[i]) : "+")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(slot == i ? Color.cyan : .clear, lineWidth: 2))
                    }
                    .accessibilityLabel("Slot \(i + 1), \(i < items.count ? String(items[i]) : "empty")")
                    .accessibilityAddTraits(slot == i ? .isSelected : [])
                }
            }
            HStack {
                TextField("Use keyboard", text: Binding(get: { value }, set: { input in
                    value = String(input.prefix(max(4, value.count)))
                    slot = min(slot, max(3, value.count - 1))
                })).textFieldStyle(.roundedBorder)
                Button {
                    value = DocsCardEmoji.replacing(value, slot: slot, with: nil)
                    slot = min(slot, max(0, value.count - 1))
                } label: { Image(systemName: "delete.left").frame(width: 44, height: 44) }
                .disabled(slot >= items.count).accessibilityLabel("Remove selected emoji")
            }
            Text("BROWSE").font(.caption).foregroundStyle(.secondary)
            let matches = DocsCardEmoji.choices(query)
            ScrollView {
                if matches.isEmpty { Text("No matches").foregroundStyle(.secondary) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 0)], spacing: 0) {
                    ForEach(matches, id: \.self) { item in
                        Button {
                            value = DocsCardEmoji.replacing(value, slot: slot, with: item.first)
                            slot = min(max(3, value.count - 1), min(slot + 1, value.count))
                        } label: { Text(item).font(.title2).frame(width: 44, height: 44) }
                    }
                }
            }.id(query)
        }
        .padding(14).frame(idealWidth: 356, idealHeight: 472)
        .buttonStyle(.plain)
    }
}

private struct DocsCardEmojiPreview: View {
    let value: String
    private let positions = [CGPoint(x: 0.58, y: 0.35), CGPoint(x: 0.82, y: 0.72),
                             CGPoint(x: 0.79, y: 0.22), CGPoint(x: 0.26, y: 0.66),
                             CGPoint(x: 0.45, y: 0.82), CGPoint(x: 0.17, y: 0.2)]

    var body: some View {
        let items = Array(value.prefix(positions.count))
        GeometryReader { geo in
            let edge = min(54, geo.size.width * 0.24, geo.size.height * 0.66)
            ForEach(items.indices, id: \.self) { i in
                let point = positions[i]
                Text(String(items[i]))
                    .font(.system(size: max(12, edge * (i == 0 ? 1 : 0.72))))
                    .rotationEffect(.degrees(i.isMultiple(of: 2) ? -8 : 6))
                    .position(x: geo.size.width * point.x, y: geo.size.height * point.y)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(value)
    }
}

enum DocsCardGallery {
    static func limit(_ value: Int) -> Int { min(6, max(1, value)) }

    static func frames(count: Int, size: CGSize) -> [CGRect] {
        let total = min(3, max(1, count))
        let width = min(size.width * 0.52, size.height * 1.3)
        let height = max(width * 0.95, size.height * 0.85)
        let step = width * 0.43
        return (0..<total).map { i in
            let distance = CGFloat(total - 1 - i)
            let x = size.width - width * 0.82 - distance * step
            let top: CGFloat = i == 1 && total == 3 ? 0.31 : (distance == 0 ? 0.06 : 0.12)
            return CGRect(x: x, y: size.height * top, width: width, height: height)
        }
    }
}

extension TextPageCard.Preview {
    var displayName: String {
        switch self {
        case .text: return "Standard"
        case .emoji: return "Emoji"
        case .split: return "Book"
        case .photo: return "Sticky Note"
        case .stack: return "Gallery"
        case .none: return "None"
        }
    }
}

/// Draw a small preview of the live page, never another editor.
private struct DocsCardPaper: View {
    let style: TextPageCard.Preview
    let excerpt: String
    let photo: UIImage?
    private var sticky: Bool { style == .photo }
    private var book: Bool { style == .split }

    private func sheet(width: CGFloat, height: CGFloat, first: Bool) -> some View {
        let ink = sticky ? Color.black : Color.primary
        let paper = sticky ? Color(red: 1, green: 0.94, blue: 0.65) : Color(uiColor: .systemBackground)
        let inset = min(12, width * 0.09)
        return VStack(alignment: .leading, spacing: 5) {
            if first, let photo {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: max(1, width - inset * 2), height: max(1, height * 0.48))
                    .clipped()
            }
            if !excerpt.isEmpty && (!book || !first || photo == nil) {
                let sample = book && !first && photo == nil ? String(excerpt.dropFirst(55)) :
                    (book && first ? String(excerpt.prefix(55)) : excerpt)
                Text(sample).font(.system(size: min(10, max(6, width * 0.062))))
                    .foregroundStyle(ink).lineLimit(5)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else if photo == nil || !first {
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(ink.opacity(0.11)).frame(width: width * (i == 2 ? 0.43 : 0.72), height: 3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(inset)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(paper, in: RoundedRectangle(cornerRadius: 6))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
    }

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * (book ? 0.9 : 0.8), max(140, geo.size.height * 2.4))
            let height = max(geo.size.height, width * 0.62)
            let side = max(1, book ? width * 0.5 : width)
            HStack(spacing: 0) {
                sheet(width: side, height: height, first: true)
                if book { sheet(width: side, height: height, first: false) }
            }
            .overlay(alignment: .top) {
                if sticky {
                    Rectangle().fill(Color(red: 0.79, green: 0.73, blue: 0.46).opacity(0.55))
                        .frame(width: width * 0.42, height: 14).offset(y: -6)
                }
            }
            .rotationEffect(.degrees(sticky ? -4 : 0))
            .position(x: geo.size.width * (book ? 0.56 : 0.68), y: height / 2 + geo.size.height * 0.14)
        }
        .padding(.bottom, -16).padding(.trailing, -16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(excerpt)
    }
}

struct DocsPageTile: View {
    static func displayTitle(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Page Title" : raw
    }

    let row: DocsPageRow
    let card: TextPageCard?
    let directory: URL
    var draftPhoto: UIImage? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    private func image(_ name: String, edge: CGFloat) -> UIImage? {
        let url = PDFAndExportManager.resolveAssetURL(filename: name, assetDirectory: directory)
        return PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: edge)
    }

    private var caption: some View {
        Text(row.excerpt.isEmpty ? "Preview of the page will be displayed here. Tap to add content." : row.excerpt)
            .lineLimit(card == nil ? (typeSize.isAccessibilitySize ? 2 : 1) : 3)
            .font(.subheadline).foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
    }

    private var marker: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let name = row.images.first, let photo = image(name, edge: 112) {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: 26, height: 21).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            }
            let lines = row.images.isEmpty ? 4 : 2
            ForEach(0..<lines, id: \.self) { i in
                Capsule().fill(.secondary.opacity(0.32))
                    .frame(width: i == lines - 1 ? 14 : 25, height: 2)
            }
            Spacer(minLength: 0)
        }
        .padding(3).frame(width: 32, height: 38, alignment: .topLeading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
        .accessibilityHidden(true)
    }

    private func gallery(_ count: Int) -> some View {
        GeometryReader { proxy in
            let frames = DocsCardGallery.frames(count: count, size: proxy.size)
            ForEach(frames.indices, id: \.self) { i in
                let rect = frames[i]
                let border = RoundedRectangle(cornerRadius: 5, style: .continuous)
                ZStack {
                    Color(white: 0.94)
                    if row.images.indices.contains(i), let photo = image(row.images[i], edge: 384) {
                        Image(uiImage: photo).resizable().scaledToFill()
                            .frame(width: rect.width, height: rect.height).clipped()
                    }
                }
                .frame(width: rect.width, height: rect.height)
                .clipShape(border)
                .overlay(border.strokeBorder(.black.opacity(0.52), lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                .rotationEffect(.degrees(i == 0 ? 3 : -3))
                .position(x: rect.midX, y: rect.midY)
            }
        }
        .padding(.trailing, -16).padding(.bottom, -16)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func preview(_ style: TextPageCard) -> some View {
        if style.preview == .emoji {
            DocsCardEmojiPreview(value: style.emoji)
        } else if style.preview == .none {
            EmptyView()
        } else if style.preview == .stack && style.imageCount <= 3 {
            gallery(style.imageCount)
        } else if style.preview == .text || style.preview == .split || style.preview == .photo {
            DocsCardPaper(style: style.preview, excerpt: row.excerpt,
                          photo: row.images.first.flatMap { image($0, edge: 384) })
        } else if row.images.isEmpty {
            HStack(spacing: 7) { marker; caption }
        } else {
            HStack(spacing: 10) {
                ZStack {
                    ForEach(0..<min(row.images.count, DocsCardGallery.limit(style.imageCount)),
                            id: \.self) { i in
                        if let photo = image(row.images[i], edge: 320) {
                            Image(uiImage: photo).resizable().scaledToFill()
                                .frame(width: 64, height: 50).clipped()
                                .overlay(Rectangle().stroke(.white, lineWidth: 2))
                                .rotationEffect(.degrees(Double(i % 3 - 1) * 8))
                                .offset(x: CGFloat(i * 6))
                        }
                    }
                }.padding(.trailing, 26)
            }
        }
    }

    var body: some View {
        let title = Self.displayTitle(row.title)
        if let card {
            let photo = draftPhoto ?? card.imageName.flatMap { image($0, edge: 640) }
            let fillsPreview = card.preview != .stack || card.imageCount <= 3
            VStack(alignment: .leading, spacing: 8) {
                if card.shape == .small && !fillsPreview {
                    Image(systemName: "doc.fill").font(.caption).foregroundStyle(.background)
                        .frame(width: 28, height: 28).background(.primary, in: Circle())
                }
                Text(title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                if !fillsPreview { Spacer(minLength: 0) }
                preview(card)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(photo == nil ? Color.primary : .white)
            .background {
                if let photo {
                    GeometryReader { geo in
                        Image(uiImage: photo).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height).clipped()
                            .overlay(Color.black.opacity(0.42))
                    }
                } else {
                    DocsCardBackdrop.gradient(card.background)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.2)))
        } else {
            HStack(spacing: 10) {
                marker
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium)).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    caption
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 6).contentShape(Rectangle())
        }
    }
}

enum DocsCardLayout {
    static func sideBySide(size: CGSize, accessibility: Bool) -> Bool {
        !accessibility && size.width >= 570 && size.height >= 386
    }
}

private struct DocsCardThumbnail: View {
    let item: TextPageCard.Preview

    private func landscape(_ tone: Color) -> some View {
        Image(systemName: "mountain.2.fill")
            .font(.system(size: 9)).foregroundStyle(.white)
            .frame(width: 19, height: 15)
            .background(tone.gradient, in: RoundedRectangle(cornerRadius: 2))
    }

    private func paper(_ color: Color, picture: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if picture { landscape(.teal) }
            ForEach(0..<(picture ? 2 : 6), id: \.self) { i in
                Capsule().fill(Color.black.opacity(0.26)).frame(width: i == 1 ? 12 : 18, height: 2)
            }
        }.padding(3).background(color, in: RoundedRectangle(cornerRadius: 3))
    }

    @ViewBuilder var body: some View {
        switch item {
        case .text:
            paper(.white, picture: true)
        case .emoji:
            ZStack {
                Text("🚀").offset(x: -8, y: 3)
                Text("🔥").font(.caption).offset(x: 8, y: -8)
                Text("😊").font(.caption2).offset(x: 10, y: 8)
            }
        case .split:
            HStack(spacing: 1) {
                paper(.white, picture: true)
                paper(.white, picture: false)
            }.scaleEffect(0.8)
        case .photo:
            paper(Color(red: 1, green: 0.94, blue: 0.65), picture: true)
                .rotationEffect(.degrees(-6))
        case .stack:
            ZStack {
                landscape(.indigo).rotationEffect(.degrees(-7)).offset(x: -8, y: -6)
                landscape(.teal).rotationEffect(.degrees(6)).offset(x: 8, y: -3)
                landscape(.orange).offset(y: 7)
            }
        case .none:
            Image(systemName: "circle.slash").font(.title3).foregroundStyle(.secondary)
        }
    }
}

enum DocsCardBackdrop {
    static let tones: [Color] = [.secondary, .blue, .purple, .pink, .orange, .green]
    static let labels = ["Default", "Blue", "Purple", "Pink", "Orange", "Green"]

    static func pagePhotos(_ images: [String]) -> [String] {
        var seen = Set<String>()
        return images.compactMap { TextPageStyle.sanitizedFilename($0) }
            .filter { seen.insert($0).inserted }.prefix(6).map { $0 }
    }

    static func gradient(_ index: Int) -> LinearGradient {
        let tone = tones[min(tones.count - 1, max(0, index))]
        return LinearGradient(colors: [tone.opacity(0.22), tone.opacity(0.07)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct DocsCardPhotoRequest: Identifiable {
    let id = UUID()
    let item: PhotosPickerItem

    static func accepts(_ id: UUID, current: UUID?, cancelled: Bool) -> Bool {
        !cancelled && current == id
    }
}

struct DocsCardEditor: View {
    let row: DocsPageRow
    let directory: URL
    let apply: (TextPageCard?, UIImage?) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var draft: TextPageCard
    @State private var asRow: Bool
    @State private var backdrop = false
    @State private var selectingEmoji = false
    @State private var request: DocsCardPhotoRequest?
    @State private var photo: UIImage?
    private var loading: Bool { request != nil }
    @State private var message: String?

    init(row: DocsPageRow, directory: URL, apply: @escaping (TextPageCard?, UIImage?) throws -> Void) {
        self.row = row
        self.directory = directory
        self.apply = apply
        _draft = State(initialValue: row.block.card ?? TextPageCard())
        _asRow = State(initialValue: false)
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Appearance", selection: $asRow) {
                Label("Page", systemImage: "doc.text").tag(true)
                Label("Card", systemImage: "rectangle.on.rectangle").tag(false)
            }.pickerStyle(.segmented)
            if !asRow {
                Text("PREVIEWS").font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3)) {
                    ForEach(TextPageCard.Preview.allCases, id: \.self) { item in
                        Button { draft.preview = item } label: {
                            DocsCardThumbnail(item: item)
                                .dynamicTypeSize(.medium)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9)
                                    .strokeBorder(draft.preview == item ? Color.cyan : .clear,
                                                  lineWidth: draft.preview == item ? (differentiateWithoutColor ? 3 : 2) : 0))
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(item.displayName)
                        .accessibilityAddTraits(draft.preview == item ? .isSelected : [])
                    }
                }
                if draft.preview == .emoji {
                    Button { selectingEmoji = true } label: {
                        HStack {
                            Text("Emoji")
                            Spacer()
                            Text(draft.emoji.isEmpty ? "Choose" : draft.emoji).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.caption)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .popover(isPresented: $selectingEmoji) {
                        DocsCardEmojiPicker(value: $draft.emoji).presentationCompactAdaptation(.popover)
                    }
                }
                if draft.preview == .stack {
                    Picker("Number of Images", selection: $draft.imageCount) {
                        ForEach(1...3, id: \.self) { count in Text("\(count)").tag(count) }
                        if let previous = row.block.card?.imageCount, (4...6).contains(previous) {
                            Text("Original stack (\(previous))").tag(previous)
                        }
                    }.pickerStyle(.menu)
                }
                Text("CUSTOM BACKGROUND").font(.caption).foregroundStyle(.secondary)
                Button { backdrop = true } label: {
                    HStack {
                        Text("Custom")
                        Spacer()
                        if let selected = photo ?? draft.imageName.flatMap({ thumbnail($0) }) {
                            Image(uiImage: selected).resizable().scaledToFill()
                                .frame(width: 44, height: 36).clipShape(RoundedRectangle(cornerRadius: 8))
                        } else if draft.background != 0 {
                            DocsCardBackdrop.gradient(draft.background).frame(width: 44, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        } else {
                            Image(systemName: "plus").frame(width: 44, height: 44)
                        }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.popover(isPresented: $backdrop) { backgrounds }
            }
            Button("Reset") { reset() }
                .foregroundStyle(.cyan)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            if let message { Text(message).font(.caption).foregroundStyle(.red) }
        }.padding(16).buttonStyle(.plain)
    }

    private func reset() {
        draft = TextPageCard()
        photo = nil
        request = nil
        asRow = false
        message = nil
    }

    private func thumbnail(_ name: String) -> UIImage? {
        let url = PDFAndExportManager.resolveAssetURL(filename: name, assetDirectory: directory)
        return PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 256)
    }

    private func chooseBackdrop(tone: Int, file: String? = nil) {
        request = nil
        message = nil
        photo = nil
        draft.backgroundFilename = file
        draft.background = tone
    }

    private func mark(_ selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color.cyan : .secondary.opacity(0.2),
                                                       lineWidth: selected ? 2 : 1)
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.black, Color.cyan).padding(4)
                }
            }
    }

    private var backdropChoices: some View {
        let photos = DocsCardBackdrop.pagePhotos(row.images)
        let columns = Array(repeating: GridItem(.flexible(minimum: 44), spacing: 5), count: 3)
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(DocsCardBackdrop.tones.indices, id: \.self) { i in
                    let selected = photo == nil && draft.imageName == nil && draft.background == i
                    Button { chooseBackdrop(tone: i) } label: {
                        DocsCardBackdrop.gradient(i).frame(height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay(mark(selected))
                    }
                    .accessibilityLabel(DocsCardBackdrop.labels[i])
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if !photos.isEmpty {
                Text("From this page").font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: columns, spacing: 5) {
                    ForEach(photos.indices, id: \.self) { i in
                        let name = photos[i]
                        let selected = photo == nil && draft.imageName == name
                        if let image = thumbnail(name) {
                            Button { chooseBackdrop(tone: draft.background, file: name) } label: {
                                GeometryReader { geo in
                                    Image(uiImage: image).resizable().scaledToFill()
                                        .frame(width: geo.size.width, height: 58).clipped()
                                }
                                .frame(height: 58)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                                .overlay(mark(selected))
                            }
                            .accessibilityLabel("Page photo \(i + 1)")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        } else {
                            Image(systemName: "photo.badge.exclamationmark").frame(height: 58)
                                .accessibilityLabel("Page photo unavailable")
                        }
                    }
                }
            }
            Button("Shuffle colors", systemImage: "shuffle") {
                if let tone = DocsCardBackdrop.tones.indices.filter({ $0 != draft.background }).randomElement() {
                    chooseBackdrop(tone: tone)
                }
            }.frame(minHeight: 44)
            PhotosPicker(selection: Binding<PhotosPickerItem?>(get: { request?.item }, set: { item in
                guard let item else { return }
                message = nil
                request = DocsCardPhotoRequest(item: item)
            }), matching: .images) {
                Label("Photo Library", systemImage: "photo.on.rectangle")
                    .frame(minHeight: 44)
            }
            if loading {
                HStack {
                    ProgressView()
                    Button("Cancel loading") { request = nil }.frame(minHeight: 44)
                }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.red) }
        }
    }

    private var backgrounds: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Backdrop").font(.headline)
                Spacer()
                Button { backdrop = false } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("Close backdrop")
            }
            ViewThatFits(in: .vertical) {
                backdropChoices.fixedSize(horizontal: false, vertical: true)
                ScrollView { backdropChoices }
            }
        }
        .padding(14).frame(idealWidth: 324, maxWidth: 324)
        .presentationCompactAdaptation(.popover)
    }

    private func sample(_ shape: TextPageCard.Shape) -> some View {
        var option = draft
        option.shape = shape
        return DocsPageTile(row: row, card: asRow ? nil : option, directory: directory, draftPhoto: photo)
            .frame(maxWidth: asRow || option.wide ? 500 : 218)
            .frame(height: asRow ? 60 : option.rowHeight)
            .padding(16)
    }

    private var carousel: some View {
        TabView(selection: $draft.shape) {
            ForEach(TextPageCard.Shape.allCases, id: \.self) { shape in
                sample(shape).tag(shape)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: asRow ? .never : .always))
        .indexViewStyle(.page(backgroundDisplayMode: .interactive))
        .accessibilityHint(asRow ? "" : "Swipe to change card shape")
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: draft.preview)
    }

    private var applyButton: some View {
        Button {
            do {
                guard request == nil else { return }
                try apply(asRow ? nil : draft, asRow ? nil : photo)
                dismiss()
            } catch { message = error.localizedDescription }
        } label: {
            Label(loading ? "Preparing photo" : "Apply Style", systemImage: "checkmark.circle.fill")
                .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.cyan, in: Capsule()).foregroundStyle(.black)
        }.disabled(loading).padding(.horizontal, 24).padding(.bottom, 20)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Configure Card").font(.headline)
                HStack {
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44) }
                        .accessibilityLabel(DocsStrings.label("Cancel"))
                        .keyboardShortcut(.cancelAction)
                }
            }.padding(.horizontal, 10)
            Divider()
            GeometryReader { geo in
                if DocsCardLayout.sideBySide(size: geo.size, accessibility: typeSize.isAccessibilitySize) {
                    HStack(spacing: 0) {
                        VStack { carousel; applyButton }
                        Divider()
                        ScrollView { choices }.frame(width: 232)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            carousel.frame(height: asRow ? 112 : 318)
                            choices
                            applyButton
                        }
                    }
                }
            }
        }
        .task(id: request?.id) {
            guard let pending = request else { return }
            do {
                guard let data = try await pending.item.loadTransferable(type: Data.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                guard DocsCardPhotoRequest.accepts(pending.id, current: request?.id, cancelled: Task.isCancelled)
                else { return }
                guard let result = PDFAndExportManager.downsampledImage(data: data, maxPixelEdge: 2048) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try Task.checkCancellation()
                photo = result
                request = nil
                message = nil
                backdrop = false
            } catch {
                guard DocsCardPhotoRequest.accepts(pending.id, current: request?.id, cancelled: Task.isCancelled)
                else { return }
                request = nil
                message = "Could not load photo. Choose a photo to try again."
            }
        }
    }
}
