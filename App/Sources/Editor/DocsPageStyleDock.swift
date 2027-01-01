import SwiftUI
import UIKit
import PhotosUI
import DocumentModel

/// Craft V07 1:1 floating bottom Page Style Bento Dock for modern Docs (`!classicToolbars`).
/// Previews directly onto the document without writing or creating undo entries until `Apply`.
struct DocsPageStyleDock: View {
    @Binding var draft: DocsPageDraft
    let directory: URL
    let apply: (DocsPageDraft, UIImage?, UIImage?) throws -> Void
    let cancel: () -> Void

    enum Mode: Equatable {
        case bento, textColor, backdrop, cover, font, separators, documentColor, layout
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var mode: Mode = .bento
    @State private var panelSize = CGSize.zero
    @State private var position = CGSize.zero
    @GestureState private var drag = CGSize.zero
    @State private var showGallery = false
    @State private var coverPicker: DocsCardPhotoRequest?
    @State private var backdropPicker: DocsCardPhotoRequest?
    private var loadingCover: Bool { coverPicker != nil }
    private var loadingBackdrop: Bool { backdropPicker != nil }

    private func selection(_ request: Binding<DocsCardPhotoRequest?>) -> Binding<PhotosPickerItem?> {
        Binding(get: { request.wrappedValue?.item }, set: { item in
            if let item { request.wrappedValue = DocsCardPhotoRequest(item: item) }
        })
    }
    @State private var failure: String?

    private let accent = Color(red: 0.18, green: 0.78, blue: 0.98)

    private var effectivePaperUI: UIColor {
        DocsPageLayout.effectivePaperUIColor(paper: draft.paper, style: draft.style)
    }

    private var effectiveTextUI: UIColor {
        DocsPageLayout.effectiveTextUIColor(paper: draft.paper, style: draft.style)
    }

    private var contrastValue: Double {
        DocsPageLayout.contrastRatio(effectiveTextUI, effectivePaperUI)
    }

    private var isLowContrast: Bool {
        contrastValue < 4.5
    }

    var body: some View {
        GeometryReader { pane in
            let base = DocsStyleScope.clamp(position, panel: panelSize, pane: pane.size)
            let proposed = CGSize(width: base.width + drag.width, height: base.height + drag.height)
            dock(in: pane.size, base: base)
                .background {
                    GeometryReader { measured in
                        Color.clear.onChange(of: measured.size, initial: true) { _, size in panelSize = size }
                    }
                }
                .offset(DocsStyleScope.clamp(proposed, panel: panelSize, pane: pane.size))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func dock(in pane: CGSize, base: CGSize) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.secondary.opacity(0.35))
                .frame(width: 36, height: 4)
                .frame(width: 96, height: 44)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        let next = CGSize(width: base.width + value.translation.width,
                                          height: base.height + value.translation.height)
                        position = DocsStyleScope.clamp(next, panel: panelSize, pane: pane)
                    })
                .accessibilityElement()
                .accessibilityLabel("Move page style panel")
                .accessibilityAction(named: Text("Reset position")) { position = .zero }

            ViewThatFits(in: .vertical) {
                modeFace.fixedSize(horizontal: false, vertical: true)
                ScrollView { modeFace }
            }
            .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.97)))

            if let failure {
                Text(failure)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
            }

            dockFooter
        }
        .frame(maxWidth: mode == .bento ? 404 : 360)
        .modifier(DocsToolSurface())
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: mode)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) {
            if mode == .bento { cancel() } else { mode = .bento }
        }
        .sheet(isPresented: $showGallery) {
            DocsStyleGallerySheet(draft: $draft) { showGallery = false }
                .presentationDetents([.medium, .large])
        }
        .onAppear { if draft.opensCover { mode = .cover } }
        .task(id: coverPicker?.id) { await loadPhoto($coverPicker, cover: true) }
        .task(id: backdropPicker?.id) { await loadPhoto($backdropPicker, cover: false) }
    }

    @ViewBuilder private var modeFace: some View {
        switch mode {
        case .bento: bentoFace
        case .textColor: textColorFace
        case .backdrop: backdropFace
        case .cover: coverFace
        case .font: fontFace
        case .separators: separatorsFace
        case .documentColor: documentColorFace
        case .layout: layoutFace
        }
    }

    private func switchMode(_ next: Mode) {
        failure = nil
        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
            mode = next
        }
    }

    // MARK: - Bento Home Face (V07 0:08 & 1:38)

    private var bentoFace: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                // Text Color tile with nib preview
                Button { switchMode(.textColor) } label: {
                    VStack(spacing: 4) {
                        Spacer(minLength: 0)
                        Text("Text Color")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "pencil.tip")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(Color(uiColor: effectiveTextUI))
                            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                        Spacer(minLength: 0)
                    }
                    .frame(width: 82, height: 82)
                    .background(tileFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("Text Color")

                // Backdrop live miniature tile
                Button { switchMode(.backdrop) } label: {
                    VStack(spacing: 4) {
                        Text("Backdrop")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ZStack(alignment: .bottom) {
                            miniBackdropPreview
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color(uiColor: effectivePaperUI))
                                .frame(width: 72, height: 40)
                                .offset(y: 6)
                                .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .padding(.top, 6)
                    .frame(maxWidth: .infinity, minHeight: 82, maxHeight: 82)
                    .background(tileFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("Backdrop")

                // Cover thumbnail tile
                Button { switchMode(.cover) } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            if let img = draft.coverPhoto {
                                Image(uiImage: img).resizable().scaledToFill()
                            } else if let name = draft.style.coverFilename,
                                      let loaded = DocsPageLayout.cover(name, directory: directory) {
                                Image(uiImage: loaded).resizable().scaledToFill()
                            } else {
                                Color.primary.opacity(0.08)
                                Image(systemName: "photo")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        Text("Cover")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                    .frame(width: 112, height: 82)
                    .background(tileFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("Cover")
            }

            HStack(spacing: 8) {
                // Font tile
                Button { switchMode(.font) } label: {
                    VStack(spacing: 2) {
                        Text(draft.style.face.displayName)
                            .font(Font(DocsPageLayout.font(draft.style.face, size: 17, bold: true)))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("Font")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 82, height: 74)
                    .background(tileFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("Font, \(draft.style.face.displayName)")

                // Separators tile
                Button { switchMode(.separators) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Separators")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        DocsSeparatorPreview(style: draft.style.separatorStyle ?? .regular,
                                             color: Color(uiColor: effectiveTextUI).opacity(0.75),
                                             height: 16)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, minHeight: 74, maxHeight: 74, alignment: .topLeading)
                    .background(tileFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("Separators")

                // Styles Gallery fanned deck tile
                Button { showGallery = true } label: {
                    ZStack(alignment: .topLeading) {
                        HStack {
                            Spacer()
                            ZStack {
                                RoundedRectangle(cornerRadius: 6).fill(Color.cyan.opacity(0.75))
                                    .frame(width: 36, height: 50).rotationEffect(.degrees(16)).offset(x: 10, y: 4)
                                RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.8))
                                    .frame(width: 36, height: 50).rotationEffect(.degrees(8)).offset(x: 4, y: 2)
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color(uiColor: effectivePaperUI))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.18)))
                                    .frame(width: 40, height: 54)
                                    .overlay(alignment: .topLeading) {
                                        Text(activePresetLabel)
                                            .font(.system(size: 8.5, weight: .semibold))
                                            .foregroundStyle(Color(uiColor: effectiveTextUI))
                                            .lineLimit(2)
                                            .padding(4)
                                    }
                            }
                            .padding(.trailing, 8)
                        }
                        Text("Styles")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 74, maxHeight: 74)
                    .background(tileFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("Style Gallery")
                .disabled(loadingCover || loadingBackdrop)

                // Paper / Document Color tile
                Button { switchMode(.documentColor) } label: {
                    ZStack(alignment: .topLeading) {
                        Color(uiColor: effectivePaperUI)
                        LinearGradient(colors: [.clear, Color.primary.opacity(0.08)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        HStack(spacing: 3) {
                            Text("Paper")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(DocsPageLayout.isDarkColor(effectivePaperUI) ? .white.opacity(0.85) : .black.opacity(0.65))
                            if isLowContrast {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.yellow)
                            }
                        }
                        .padding(8)
                    }
                    .frame(width: 78, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.12)))
                }
                .accessibilityLabel("Document Color")
                .accessibilityValue(isLowContrast ? "Low contrast warning" : "")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
    }

    private var tileFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
    }

    private var activePresetLabel: String {
        if let pid = draft.style.presetID,
           let match = DocsPagePreset.all.first(where: { $0.id == pid }), match.matches(draft) {
            return match.name
        }
        return draft.hasChanges || draft.original != nil ? "Custom\nStyle" : "Original"
    }

    @ViewBuilder private var miniBackdropPreview: some View {
        switch draft.style.backdropKind ?? .none {
        case .none:
            Color.clear
        case .solid:
            draft.style.backdropPrimaryHex.flatMap { DocsPageLayout.color(hex: $0) } ?? Color.secondary.opacity(0.25)
        case .gradient:
            let c1 = draft.style.backdropPrimaryHex.flatMap { DocsPageLayout.color(hex: $0) } ?? Color.cyan.opacity(0.4)
            let c2 = draft.style.backdropSecondaryHex.flatMap { DocsPageLayout.color(hex: $0) } ?? Color.blue.opacity(0.3)
            LinearGradient(colors: [c1, c2], startPoint: DocsPageLayout.gradientPoints(draft.style).start,
                               endPoint: DocsPageLayout.gradientPoints(draft.style).end)
        case .image:
            if let img = draft.backdropPhoto {
                Image(uiImage: img).resizable().scaledToFill()
            } else if let name = draft.style.backdropFilename,
                      let loaded = DocsPageLayout.cover(name, directory: directory) {
                Image(uiImage: loaded).resizable().scaledToFill()
            } else {
                Color.secondary.opacity(0.25)
            }
        }
    }

    // MARK: - Sub-panel Header (Reset + Close to Bento)

    private func subHeader(_ title: String, showWarning: Bool = false, reset: (() -> Void)? = nil) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            if showWarning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
                    .accessibilityLabel("Low contrast warning")
            }
            Spacer()
            if let reset {
                Button(action: reset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Reset \(title)")
            }
            Button { switchMode(.bento) } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .accessibilityLabel("Back to Page Style")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    // MARK: - Text Color Sub-panel (V07 0:10)

    private var textColorFace: some View {
        let swatches: [(String, String?)] = [
            ("Auto", nil), ("Charcoal", "#1F2225"), ("White", "#F4F4F4"),
            ("Plum", "#6D1B7B"), ("Navy", "#1D358A"), ("Teal", "#164E63"),
            ("Pine", "#145A4A"), ("Forest", "#157347"), ("Amber", "#8A4B08"),
            ("Crimson", "#7F1D1D"), ("Berry", "#831843")
        ]
        return VStack(alignment: .leading, spacing: 8) {
            subHeader("Text Color", showWarning: isLowContrast) {
                draft.style.textColorHex = nil
                draft.style.presetID = nil
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 10) {
                ForEach(swatches.indices, id: \.self) { i in
                    let (label, hex) = swatches[i]
                    let selected = draft.style.textColorHex == hex
                    Button {
                        draft.style.textColorHex = hex
                        draft.style.presetID = nil
                    } label: {
                        ZStack {
                            if let hex, let c = DocsPageLayout.color(hex: hex) {
                                Circle().fill(c)
                            } else {
                                Circle().fill(LinearGradient(colors: [.black, .white],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                            }
                        }
                        .frame(width: 36, height: 36)
                        .overlay(Circle().stroke(selected ? accent : Color.primary.opacity(0.18), lineWidth: selected ? 2.5 : 1))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(label)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                ColorPicker("Custom text color", selection: Binding(
                    get: { Color(uiColor: effectiveTextUI) },
                    set: {
                        draft.style.textColorHex = DocsPageLayout.hexString(from: $0)
                        draft.style.presetID = nil
                    }
                ), supportsOpacity: false)
                .labelsHidden()
                .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 14)

            if isLowContrast {
                Text(String(format: "Contrast %.1f∶1 — consider a higher-contrast ink.", contrastValue))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
            }
        }
    }

    // MARK: - Backdrop Sub-panel (V07 0:45)

    private func backdropColor(_ title: String, end: Bool = false) -> some View {
        ColorPicker(title, selection: Binding(
            get: {
                let hex = end ? draft.style.backdropSecondaryHex : draft.style.backdropPrimaryHex
                return DocsPageLayout.color(hex: hex) ?? .gray
            },
            set: { color in
                let hex = DocsPageLayout.hexString(from: color)
                if end { draft.style.backdropSecondaryHex = hex }
                else { draft.style.backdropPrimaryHex = hex }
                draft.style.presetID = nil
            }
        ), supportsOpacity: false)
        .font(.subheadline)
        .frame(minHeight: 44)
    }

    private var gradientControls: some View {
        VStack {
            HStack(spacing: 20) {
                backdropColor("Start")
                backdropColor("End", end: true)
            }
            Picker("Direction", selection: Binding(
                get: { draft.style.gradientDirection ?? .diagonal },
                set: { draft.style.gradientDirection = $0; draft.style.presetID = nil }
            )) {
                ForEach(TextPageStyle.GradientDirection.allCases, id: \.self) { direction in
                    let icon = direction == .horizontal ? "arrow.right" : direction == .vertical ? "arrow.down" :
                        direction == .rising ? "arrow.up.right" : "arrow.down.right"
                    Image(systemName: icon).accessibilityLabel(direction.rawValue.capitalized).tag(direction)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 14)
    }

    private var backdropFace: some View {
        let solidOptions: [(String, String)] = [
            ("Light Gray", "#E5E7EB"), ("Soft Yellow", "#FDE68A"), ("Sky Blue", "#BFDBFE"),
            ("Mint Green", "#BBF7D0"), ("Soft Pink", "#FBCFE8"), ("Charcoal", "#1F2937")
        ]
        let gradients: [(String, String, String)] = [
            ("Sunset", "#FFD2B8", "#F7A6B2"),
            ("Ocean", "#A7E0F5", "#7BAAF7"),
            ("Meadow", "#CDE8D3", "#88C9A1"),
            ("Twilight", "#1C2541", "#5BC0BE"),
            ("Lavender", "#E3D6FF", "#F5D0FE"),
            ("Warm Sand", "#F3E5D0", "#D6BFA2"),
            ("Orchid", "#FFD9ED", "#B8AAFD"), ("Apricot", "#FFE6A7", "#FAAC85"),
            ("Lagoon", "#C3F6E2", "#68B8D6"), ("Cloud", "#F8FAFF", "#CCD6E8"),
            ("Pine", "#12423A", "#071D26"), ("Midnight", "#283E65", "#090E19")
        ]
        let kind = draft.style.backdropKind ?? .none

        return VStack(alignment: .leading, spacing: 10) {
            subHeader("Backdrop") {
                backdropPicker = nil
                draft.style.backdropKind = TextPageStyle.BackdropKind.none
                draft.style.backdropPrimaryHex = nil
                draft.style.gradientDirection = nil
                draft.style.backdropSecondaryHex = nil
                draft.style.backdropFilename = nil
                draft.style.backdropBlur = false
                draft.backdropPhoto = nil
                draft.removeBackdrop = true
                draft.style.presetID = nil
            }

            // 4-segment icon selector (None, Solid, Gradient, Image)
            HStack(spacing: 6) {
                backdropTab(.none, icon: "circle.slash", label: "None", active: kind == .none)
                backdropTab(.solid, icon: "square.fill", label: "Solid", active: kind == .solid)
                backdropTab(.gradient, icon: "rectangle.inset.filled", label: "Gradient", active: kind == .gradient)
                backdropTab(.image, icon: "photo", label: "Image", active: kind == .image)
            }
            .padding(.horizontal, 14)

            if kind == .solid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                    ForEach(solidOptions, id: \.1) { name, hex in
                        Button {
                            draft.style.backdropKind = .solid
                            draft.style.backdropPrimaryHex = hex
                            draft.style.backdropSecondaryHex = nil
                            draft.style.presetID = nil
                        } label: {
                            Circle()
                                .fill(DocsPageLayout.color(hex: hex) ?? .gray)
                                .frame(width: 38, height: 38)
                                .overlay(Circle()
                                    .stroke(draft.style.backdropPrimaryHex == hex ? accent : Color.primary.opacity(0.14),
                                            lineWidth: draft.style.backdropPrimaryHex == hex ? 2.5 : 1))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(name) solid backdrop")
                        .accessibilityAddTraits(draft.style.backdropPrimaryHex == hex ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 14)
                backdropColor("Custom color").padding(.horizontal, 14)
            } else if kind == .gradient {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 8) {
                    ForEach(gradients, id: \.0) { name, c1Hex, c2Hex in
                        let selected = draft.style.backdropPrimaryHex == c1Hex && draft.style.backdropSecondaryHex == c2Hex
                        Button {
                            draft.style.backdropKind = .gradient
                            draft.style.backdropPrimaryHex = c1Hex
                            draft.style.backdropSecondaryHex = c2Hex
                            draft.style.presetID = nil
                        } label: {
                            Circle()
                                .fill(LinearGradient(colors: [
                                    DocsPageLayout.color(hex: c1Hex) ?? .gray,
                                    DocsPageLayout.color(hex: c2Hex) ?? .gray
                                ], startPoint: DocsPageLayout.gradientPoints(draft.style).start, endPoint: DocsPageLayout.gradientPoints(draft.style).end))
                                .frame(width: 40, height: 40)
                                .overlay(Circle()
                                    .stroke(selected ? accent : Color.primary.opacity(0.12), lineWidth: selected ? 2.5 : 1))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(name) gradient")
                    }
                }
                .padding(.horizontal, 14)
                gradientControls
            } else if kind == .image {
                HStack(spacing: 10) {
                    PhotosPicker(selection: selection($backdropPicker), matching: .images) {
                        Label(loadingBackdrop ? "Loading…" : "Photo Library", systemImage: "photo.on.rectangle")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(tileFill, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(loadingBackdrop)
                    if draft.backdropPhoto != nil || draft.style.backdropFilename != nil {
                        Button(role: .destructive) {
                            draft.backdropPhoto = nil
                            draft.style.backdropFilename = nil
                            draft.removeBackdrop = true
                            backdropPicker = nil
                            draft.style.backdropKind = TextPageStyle.BackdropKind.none
                            draft.style.presetID = nil
                        } label: {
                            Image(systemName: "trash")
                                .frame(width: 44, height: 44)
                                .background(tileFill, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .accessibilityLabel("Remove backdrop image")
                    }
                }
                .padding(.horizontal, 14)
            }

            if kind != .none {
                Toggle("Blur Backdrop", isOn: Binding(
                    get: { draft.style.backdropBlur == true },
                    set: { draft.style.backdropBlur = $0 }
                ))
                .font(.subheadline)
                .padding(.horizontal, 14)

                HStack(spacing: 8) {
                    effectPill(.immersive, title: "Immersive")
                    effectPill(.faded, title: "Faded")
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private func backdropTab(_ kind: TextPageStyle.BackdropKind, icon: String, label: String, active: Bool) -> some View {
        Button {
            draft.style.backdropKind = kind
            if kind == .solid && draft.style.backdropPrimaryHex == nil {
                draft.style.backdropPrimaryHex = "#E5E7EB"
            } else if kind == .gradient {
                if draft.style.backdropPrimaryHex == nil { draft.style.backdropPrimaryHex = "#A7E0F5" }
                if draft.style.backdropSecondaryHex == nil { draft.style.backdropSecondaryHex = "#7BAAF7" }
            }
            if kind != .image {
                backdropPicker = nil
                draft.backdropPhoto = nil
            }
            draft.style.presetID = nil
        } label: {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(active ? (colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)) : .clear,
                            in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(active ? accent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func effectPill(_ effect: TextPageStyle.BackdropEffect, title: String) -> some View {
        let active = (draft.style.backdropEffect ?? .immersive) == effect
        return Button {
            draft.style.backdropEffect = effect
        } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(active ? accent.opacity(0.22) : tileFill, in: Capsule())
                .overlay(Capsule().stroke(active ? accent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: - Cover Sub-panel (V07 1:08)

    private var coverFace: some View {
        let hasCover = draft.coverPhoto != nil || draft.style.coverFilename != nil
        return VStack(alignment: .leading, spacing: 10) {
            subHeader("Cover") {
                draft.coverPhoto = nil
                coverPicker = nil
                draft.style.coverFilename = nil
                draft.style.coverDescription = ""
                draft.style.coverPosition = 0.5
            }
            HStack(spacing: 8) {
                PhotosPicker(selection: selection($coverPicker), matching: .images) {
                    Label(loadingCover ? "Preparing photo…" : (hasCover ? "Change Cover" : "Choose from Photos"),
                          systemImage: "photo.on.rectangle")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(tileFill, in: RoundedRectangle(cornerRadius: 10))
                }
                .disabled(loadingCover)
                Menu {
                    ForEach(DocsCoverDesign.allCases, id: \.rawValue) { design in
                        Button(design.rawValue) {
                            failure = nil
                            design.stage(in: &draft)
                        }
                        .accessibilityHint(design.description)
                    }
                } label: {
                    Image(systemName: "paintpalette")
                        .frame(width: 44, height: 44)
                        .background(tileFill, in: RoundedRectangle(cornerRadius: 10))
                }
                .disabled(loadingCover)
                .accessibilityLabel("Choose an illustrated cover")
            }
            .padding(.horizontal, 14)

            if hasCover {
                VStack(spacing: 6) {
                    TextField("Cover description", text: $draft.style.coverDescription)
                        .textFieldStyle(.roundedBorder)
                        .font(.subheadline)
                    HStack {
                        Image(systemName: "arrow.up").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $draft.style.coverPosition, in: 0...1)
                            .accessibilityLabel("Cover position")
                        Image(systemName: "arrow.down").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Remove Cover", role: .destructive) {
                        draft.coverPhoto = nil
                        coverPicker = nil
                        draft.style.coverFilename = nil
                        draft.style.coverDescription = ""
                        draft.style.coverPosition = 0.5
                    }
                    .font(.subheadline)
                }
                .padding(.horizontal, 14)
            }
        }
    }

    // MARK: - Font Sub-panel (V07 1:31)

    private var fontFace: some View {
        VStack(alignment: .leading, spacing: 10) {
            subHeader("Font") {
                draft.style.face = .system
                draft.style.spacing = .regular
                draft.style.presetID = nil
            }
            HStack(spacing: 6) {
                ForEach(TextPageStyle.Face.allCases, id: \.self) { face in
                    let active = draft.style.face == face
                    Button {
                        draft.style.face = face
                        draft.style.presetID = nil
                    } label: {
                        Text(face == .system ? "Aa System" : face.shortGlyph)
                            .font(Font(DocsPageLayout.font(face, size: face == .system ? 13 : 16, bold: true)))
                            .lineLimit(1)
                            .frame(maxWidth: face == .system ? .infinity : 54, minHeight: 38)
                            .background(active ? accent.opacity(0.22) : tileFill, in: Capsule())
                            .overlay(Capsule().stroke(active ? accent : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(face.displayName)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)

            Picker("Line spacing", selection: $draft.style.spacing) {
                ForEach(TextPageStyle.Spacing.allCases, id: \.self) {
                    Text($0.rawValue.capitalized).tag($0)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)

            if draft.typographyChanged {
                Toggle("Update matching body text", isOn: $draft.updateBody)
                    .font(.footnote)
                    .padding(.horizontal, 14)
            }
        }
    }

    // MARK: - Separators Sub-panel (V07 1:42 & 1:53)

    private var separatorsFace: some View {
        VStack(alignment: .leading, spacing: 8) {
            subHeader("Separator Style") {
                draft.style.separatorStyle = .regular
                draft.style.presetID = nil
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                ForEach(TextPageStyle.SeparatorStyle.allCases, id: \.self) { sep in
                    let active = (draft.style.separatorStyle ?? .regular) == sep
                    Button {
                        draft.style.separatorStyle = sep
                        draft.style.presetID = nil
                    } label: {
                        VStack(spacing: 4) {
                            DocsSeparatorPreview(style: sep, color: Color(uiColor: effectiveTextUI).opacity(0.8), height: 18)
                            Text(sep.displayName)
                                .font(.caption2)
                                .foregroundStyle(active ? accent : .secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .background(active ? accent.opacity(0.14) : tileFill,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(active ? accent : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(sep.displayName) separator")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
        }
    }

    // MARK: - Document Color Sub-panel (V07 2:50 & 3:01)

    private var documentColorFace: some View {
        let presets: [(String, PaperThemeColor, String?)] = [
            ("Lilac", .white, "#EAEAFD"), ("White", .white, "#FFFFFF"),
            ("Ink", .dark, "#1B1B1F"), ("Orchid", .white, "#F7E6FA"),
            ("Sky", .white, "#DCEBFF"), ("Aqua", .white, "#C9F6F5"),
            ("Mint", .white, "#CCF7E5"), ("Sage", .white, "#D4F5DC"),
            ("Butter", .cream, "#FFF8C2"), ("Blush", .white, "#FDE0DC"),
            ("Rose", .white, "#FBE4F0")
        ]
        return VStack(alignment: .leading, spacing: 8) {
            subHeader("Document Color", showWarning: isLowContrast) {
                draft.paper = draft.originalPaper
                draft.style.documentColorHex = nil
                draft.style.presetID = nil
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 10) {
                ForEach(presets.indices, id: \.self) { i in
                    let (name, paper, hex) = presets[i]
                    let selected = draft.style.documentColorHex == hex && draft.paper == paper
                    Button {
                        draft.paper = paper
                        draft.style.documentColorHex = hex
                        draft.style.presetID = nil
                    } label: {
                        Circle()
                            .fill(hex.flatMap { DocsPageLayout.color(hex: $0) } ?? Color(rgba: paper.lightColor))
                            .frame(width: 36, height: 36)
                            .overlay(Circle().stroke(selected ? accent : Color.primary.opacity(0.18),
                                                     lineWidth: selected ? 2.5 : 1))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                ColorPicker("Custom paper color", selection: Binding(
                    get: { Color(uiColor: effectivePaperUI) },
                    set: { color in
                        guard let hex = DocsPageLayout.hexString(from: color) else { return }
                        draft.style.documentColorHex = hex
                        if let ui = DocsPageLayout.uiColor(hex: hex) {
                            draft.paper = DocsPageLayout.isDarkColor(ui) ? .dark : .white
                        }
                        draft.style.presetID = nil
                    }
                ), supportsOpacity: false)
                .labelsHidden()
                .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 14)

            if isLowContrast {
                Text(String(format: "Contrast %.1f∶1 — adjust Text Color for readability.", contrastValue))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
            }
        }
    }

    // MARK: - Layout Sub-panel (Wide / Show Title)

    private var layoutFace: some View {
        VStack(alignment: .leading, spacing: 10) {
            subHeader("Layout") {
                draft.style.showTitle = true
                draft.style.wide = false
                draft.style.spacing = .regular
            }
            Toggle("Show title", isOn: $draft.style.showTitle)
                .font(.subheadline)
                .padding(.horizontal, 14)
            Toggle("Wide pageless layout", isOn: $draft.style.wide)
                .font(.subheadline)
                .padding(.horizontal, 14)
            Picker("Line spacing", selection: $draft.style.spacing) {
                ForEach(TextPageStyle.Spacing.allCases, id: \.self) {
                    Text($0.rawValue.capitalized).tag($0)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
        }
    }

    // MARK: - Footer Actions (Layout, Cancel, Apply)

    private var dockFooter: some View {
        HStack(spacing: 8) {
            Button {
                switchMode(mode == .layout ? .bento : .layout)
            } label: {
                Label("Layout", systemImage: "rectangle.leadingthird.inset.filled")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(mode == .layout ? accent.opacity(0.20) : tileFill, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Layout options")

            Button("Reset") {
                coverPicker = nil
                backdropPicker = nil
                failure = nil
                draft.resetToOriginal()
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .buttonStyle(.plain)

            Spacer()

            Button(DocsStrings.label("Cancel"), action: cancel)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)

            Button {
                do {
                    try apply(draft, draft.coverPhoto, draft.backdropPhoto)
                    cancel()
                } catch {
                    failure = error.localizedDescription
                }
            } label: {
                Text("Apply")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(accent, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(loadingCover || loadingBackdrop)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    // MARK: - Bounded Image Loaders

    @MainActor
    private func loadPhoto(_ request: Binding<DocsCardPhotoRequest?>, cover: Bool) async {
        guard let pending = request.wrappedValue else { return }
        let session = draft.presentationID
        @MainActor func current() -> Bool {
            session == draft.presentationID &&
                DocsCardPhotoRequest.accepts(pending.id, current: request.wrappedValue?.id, cancelled: Task.isCancelled)
        }
        failure = nil
        defer { if current() { request.wrappedValue = nil } }
        do {
            guard let data = try await pending.item.loadTransferable(type: Data.self) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            guard current() else { return }
            let image = await Task.detached(priority: .userInitiated) {
                PDFAndExportManager.downsampledImage(data: data, maxPixelEdge: 2048)
            }.value
            guard current() else { return }
            guard let image else { throw CocoaError(.fileReadCorruptFile) }
            if cover {
                draft.coverPhoto = image
                draft.style.coverPosition = 0.5
                draft.style.coverDescription = ""
            } else {
                draft.backdropPhoto = image
                draft.removeBackdrop = false
                draft.style.backdropKind = .image
                draft.style.presetID = nil
            }
        } catch {
            if current() { failure = cover ? "Could not load cover photo." : "Could not load backdrop photo." }
        }
    }
}
