import SwiftUI
import UIKit
import PhotosUI
import DocumentModel

struct DocsCardRequest: Identifiable {
    let row: DocsPageRow
    let session: DocsBlockSession
    var id: UUID { session.id }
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

    @ViewBuilder private func preview(_ style: TextPageCard) -> some View {
        if style.preview == .emoji {
            Text(style.emoji).font(.largeTitle).rotationEffect(.degrees(-10))
        } else if style.preview == .none {
            EmptyView()
        } else if style.preview == .text || row.images.isEmpty {
            HStack(spacing: 7) { marker; caption }
        } else {
            HStack(spacing: 10) {
                ZStack {
                    ForEach(0..<min(row.images.count, style.preview == .stack ? max(1, min(6, style.imageCount)) : 1),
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
            VStack(alignment: .leading, spacing: 8) {
                if card.shape == .small {
                    Image(systemName: "doc.fill").font(.caption).foregroundStyle(.background)
                        .frame(width: 28, height: 28).background(.primary, in: Circle())
                }
                Text(title).font(.headline).lineLimit(1)
                Spacer(minLength: 0)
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
                        .accessibilityLabel(["Text", "Emoji", "Image and text", "Photo", "Image stack", "None"][item.rawValue])
                        .accessibilityAddTraits(draft.preview == item ? .isSelected : [])
                    }
                }
                if draft.preview == .emoji {
                    TextField("Emoji", text: $draft.emoji).textFieldStyle(.roundedBorder)
                        .onChange(of: draft.emoji) { _, value in draft.emoji = String(value.prefix(6)) }
                }
                if draft.preview == .stack { Stepper("\(draft.imageCount) images", value: $draft.imageCount, in: 1...6) }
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
