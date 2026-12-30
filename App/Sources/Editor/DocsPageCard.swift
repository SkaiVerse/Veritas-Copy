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

struct DocsPageTile: View {
    let row: DocsPageRow
    let card: TextPageCard?
    let directory: URL
    var draftPhoto: UIImage? = nil

    private func image(_ name: String, edge: CGFloat) -> UIImage? {
        let url = PDFAndExportManager.resolveAssetURL(filename: name, assetDirectory: directory)
        return PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: edge)
    }

    private var caption: some View {
        Text(row.excerpt.isEmpty ? "Preview of the page will be displayed here. Tap to add content." : row.excerpt)
            .lineLimit(card == nil ? 1 : 3).font(.subheadline).foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
    }

    private var marker: some View {
        Image(systemName: "doc.text.fill").font(.title2)
            .foregroundStyle(.secondary).frame(width: 32, height: 38)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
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
        } else if style.preview == .text || row.images.isEmpty {
            HStack(spacing: 7) { marker; caption }
        } else {
            HStack(spacing: 10) {
                ZStack {
                    ForEach(0..<min(row.images.count, style.preview == .stack ? DocsCardGallery.limit(style.imageCount) : 1),
                            id: \.self) { i in
                        if let photo = image(row.images[i], edge: 320) {
                            Image(uiImage: photo).resizable().scaledToFill()
                                .frame(width: 64, height: 50).clipped()
                                .overlay(Rectangle().stroke(.white, lineWidth: 2))
                                .rotationEffect(.degrees(Double(i % 3 - 1) * 8))
                                .offset(x: CGFloat(i * 6))
                        }
                    }
                }.padding(.trailing, style.preview == .stack ? 26 : 0)
                if style.preview == .split { caption }
            }
        }
    }

    var body: some View {
        let title = row.title.isEmpty ? "Page Title" : row.title
        if let card {
            let photo = draftPhoto ?? card.imageName.flatMap { image($0, edge: 640) }
            let fillsPreview = card.preview == .emoji || (card.preview == .stack && card.imageCount <= 3)
            VStack(alignment: .leading, spacing: 8) {
                if card.shape == .small && !fillsPreview {
                    Image(systemName: "doc.fill").font(.caption).foregroundStyle(.background)
                        .frame(width: 28, height: 28).background(.primary, in: Circle())
                }
                Text(title).font(.headline).lineLimit(1)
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
                    let colors: [Color] = [.secondary, .blue, .purple, .pink, .orange, .green]
                    let tone = colors[min(colors.count - 1, max(0, card.background))]
                    LinearGradient(colors: [tone.opacity(0.22), tone.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.2)))
        } else {
            HStack(spacing: 10) {
                marker
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium)).lineLimit(1)
                    caption
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 6).contentShape(Rectangle())
        }
    }
}

struct DocsCardEditor: View {
    let row: DocsPageRow
    let directory: URL
    let apply: (TextPageCard?, UIImage?) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: TextPageCard
    @State private var asRow: Bool
    @State private var backdrop = false
    @State private var selectingEmoji = false
    @State private var picker: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var loading = false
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
                            Image(systemName: ["doc.text", "face.smiling", "rectangle.split.2x1", "photo", "photo.stack", "nosign"][item.rawValue])
                                .font(.title3).frame(maxWidth: .infinity, minHeight: 46)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(draft.preview == item ? Color.cyan : .clear, lineWidth: 2))
                        }
                        .accessibilityLabel(["Text", "Emoji", "Image and text", "Photo", "Gallery", "None"][item.rawValue])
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
                    HStack { Text("Custom"); Spacer(); Image(systemName: "plus").frame(width: 44, height: 44) }
                }.popover(isPresented: $backdrop) { backgrounds }
            }
            Button("Reset") { reset() }.foregroundStyle(.cyan)
            if let message { Text(message).font(.caption).foregroundStyle(.red) }
        }.padding(16).buttonStyle(.plain)
    }

    private func reset() {
        draft = TextPageCard()
        photo = nil
        picker = nil
        loading = false
        asRow = false
        message = nil
    }

    private var backgrounds: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Backdrop").font(.headline)
                Spacer()
                Button("Close", systemImage: "xmark.circle.fill") { backdrop = false }.labelStyle(.iconOnly)
            }
            HStack {
                let tones: [Color] = [.secondary, .blue, .purple, .pink, .orange, .green]
                ForEach(tones.indices, id: \.self) { i in
                    Button {
                        picker = nil
                        loading = false
                        photo = nil
                        draft.backgroundFilename = nil
                        draft.background = i
                        backdrop = false
                    } label: {
                        Circle().fill(tones[i]).frame(width: 31, height: 31)
                    }.accessibilityLabel(["Default", "Blue", "Purple", "Pink", "Orange", "Green"][i])
                }
            }
            PhotosPicker(selection: $picker, matching: .images) {
                Label("Photo Library", systemImage: "photo.on.rectangle")
            }
        }.padding().frame(width: 288).presentationCompactAdaptation(.popover)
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
        VStack {
            TabView(selection: $draft.shape) {
                ForEach(TextPageCard.Shape.allCases, id: \.self) { shape in
                    sample(shape).tag(shape)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: asRow ? .never : .always))
            .indexViewStyle(.page(backgroundDisplayMode: .interactive))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: draft.preview)
            Button {
                do {
                    try apply(asRow ? nil : draft, asRow ? nil : photo)
                    dismiss()
                } catch { message = error.localizedDescription }
            } label: {
                Label(loading ? "Preparing photo" : "Apply Style", systemImage: "checkmark.circle.fill")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.cyan, in: Capsule()).foregroundStyle(.black)
            }.disabled(loading).padding(.horizontal, 24).padding(.bottom, 20)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Configure Card").font(.headline)
                HStack {
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44) }
                        .accessibilityLabel("Cancel")
                }
            }.padding(.horizontal, 10)
            Divider()
            GeometryReader { geo in
                if geo.size.width >= 570 {
                    HStack(spacing: 0) {
                        carousel
                        Divider()
                        ScrollView { choices }.frame(width: 232)
                    }
                } else {
                    VStack {
                        carousel.frame(height: max(260, geo.size.height * 0.5))
                        ScrollView { choices }
                    }
                }
            }
        }
        .task(id: picker) {
            guard let picker else { return }
            loading = true
            defer { if !Task.isCancelled { loading = false } }
            do {
                guard let data = try await picker.loadTransferable(type: Data.self),
                      let result = PDFAndExportManager.downsampledImage(data: data, maxPixelEdge: 2048)
                else { throw CocoaError(.fileReadCorruptFile) }
                try Task.checkCancellation()
                photo = result
                message = nil
                backdrop = false
            } catch { if !Task.isCancelled { message = "Could not load photo" } }
        }
    }
}
