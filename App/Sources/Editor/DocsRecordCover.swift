import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers
import PhotosUI
import DocumentModel

enum DocsCoverImage {
    enum Failure: LocalizedError {
        case invalid
        var errorDescription: String? { "Couldn’t prepare this cover. Choose another image." }
    }

    static func thumbnail(_ source: CGImageSource, pixels: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    static func prepare(_ source: CGImageSource, store: VeritasLibraryStore) throws -> Data {
        for pixels in [1440, 1024, 720, 480] {
            try Task.checkCancellation()
            guard let image = thumbnail(source, pixels: pixels) else { throw Failure.invalid }
            let bytes = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw Failure.invalid }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw Failure.invalid }
            if bytes.length <= CollectionRecord.coverLimit {
                let data = bytes as Data
                _ = try store.importDeduplicatedAssetDataOrThrow(data, fileExtension: "jpg")
                return data
            }
        }
        throw Failure.invalid
    }

    static func load(file: URL, store: VeritasLibraryStore) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            var result: Result<Data, Error>?
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &error) { url in
                result = Result {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw Failure.invalid }
                    return try prepare(source, store: store)
                }
            }
            if let error { throw error }
            guard let result else { throw Failure.invalid }
            return try result.get()
        }.value
    }

    static func load(photo: PhotosPickerItem, store: VeritasLibraryStore) async throws -> Data {
        guard let data = try await photo.loadTransferable(type: Data.self) else { throw Failure.invalid }
        return try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw Failure.invalid }
            return try prepare(source, store: store)
        }.value
    }
}

struct DocsCoverRequest: Equatable {
    let data: Data
    let pixels: Int
}

struct DocsCoverView: View {
    let data: Data
    let pixels: Int
    var cornerRadius: CGFloat = 7
    @State private var loadedRequest: DocsCoverRequest?
    @State private var image: CGImage?
    @State private var invalid = false

    var body: some View {
        let request = DocsCoverRequest(data: data, pixels: pixels)
        GeometryReader { proxy in
            if loadedRequest == request, let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
            } else if loadedRequest == request && invalid {
                Label("Unavailable cover", systemImage: "photo.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.secondary.opacity(0.08))
            } else { ProgressView() }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .task(id: request) {
            loadedRequest = nil
            image = nil
            invalid = false
            let bytes = data, bound = pixels
            let loaded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
                return DocsCoverImage.thumbnail(source, pixels: bound)
            }.value
            guard !Task.isCancelled else { return }
            image = loaded
            invalid = loaded == nil
            loadedRequest = request
        }
    }
}
