import AVFoundation
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import zlib

/// Copies picked photos and videos into the app's temporary folder, ready to share.
enum PhotoImporter {
    enum ImportError: Error {
        case unsupported
        case unreadable
    }

    static let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Shared", isDirectory: true)

    static func clearFolder() {
        try? FileManager.default.removeItem(at: folder)
    }

    static func load(_ provider: NSItemProvider, convertToJPEG: Bool) async throws -> SharedFile {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        guard let type = types.first(where: { $0.conforms(to: .image) })
                ?? types.first(where: { $0.conforms(to: .movie) }) else {
            throw ImportError.unsupported
        }
        let isVideo = type.conforms(to: .movie)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = UUID().uuidString
        var url = try await copyFile(from: provider, type: type, id: id)

        if convertToJPEG, type.conforms(to: .heic) || type.conforms(to: .heif) {
            let jpeg = folder.appendingPathComponent(id + ".converted.jpg")
            if writeJPEG(from: url, to: jpeg) {
                try? FileManager.default.removeItem(at: url)
                url = jpeg
            }
        }

        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let fileExtension = url.pathExtension.lowercased()
        let mime = UTType(filenameExtension: fileExtension)?.preferredMIMEType ?? "application/octet-stream"

        return SharedFile(
            id: id,
            name: cleanName(provider.suggestedName, fileExtension: fileExtension, isVideo: isVideo),
            url: url,
            size: size,
            crc: try checksum(of: url),
            isVideo: isVideo,
            mime: mime,
            thumbnail: await thumbnail(of: url, isVideo: isVideo)
        )
    }

    private static func copyFile(from provider: NSItemProvider, type: UTType, id: String) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { source, error in
                guard let source else {
                    continuation.resume(throwing: error ?? ImportError.unreadable)
                    return
                }
                // The system deletes its file when this closure returns, so copy it now.
                var fileExtension = source.pathExtension
                if fileExtension.isEmpty { fileExtension = type.preferredFilenameExtension ?? "dat" }
                let destination = folder.appendingPathComponent(id + "." + fileExtension)
                do {
                    try FileManager.default.copyItem(at: source, to: destination)
                    continuation.resume(returning: destination)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Keeps the date, location and orientation stored in the photo.
    private static func writeJPEG(from source: URL, to destination: URL) -> Bool {
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
              let output = CGImageDestinationCreateWithURL(
                destination as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        let options = [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary
        CGImageDestinationAddImageFromSource(output, input, CGImageSourceGetPrimaryImageIndex(input), options)
        return CGImageDestinationFinalize(output)
    }

    /// Removes characters that Windows, macOS or Linux don't allow in file names.
    private static func cleanName(_ suggested: String?, fileExtension: String, isVideo: Bool) -> String {
        let banned = CharacterSet(charactersIn: "<>:\"/\\|?*").union(.controlCharacters)
        var base = (suggested ?? "").components(separatedBy: banned).joined(separator: "_")
        let oldExtension = (base as NSString).pathExtension
        if !oldExtension.isEmpty, UTType(filenameExtension: oldExtension)?.isDeclared == true {
            base = (base as NSString).deletingPathExtension
        }
        base = String(base.trimmingCharacters(in: CharacterSet(charactersIn: " .")).prefix(100))
        if base.isEmpty { base = isVideo ? "Video" : "Photo" }
        return base + "." + fileExtension
    }

    private static func checksum(of url: URL) throws -> UInt32 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var value: uLong = crc32(0, nil, 0)
        var finished = false
        while !finished {
            try autoreleasepool {
                guard let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty else {
                    finished = true
                    return
                }
                chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                    value = crc32(value, raw.bindMemory(to: UInt8.self).baseAddress, uInt(raw.count))
                }
            }
        }
        return UInt32(truncatingIfNeeded: value)
    }

    private static func thumbnail(of url: URL, isVideo: Bool) async -> Data {
        var image: CGImage?
        if isVideo {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 480)
            image = try? await generator.image(at: .zero).image
        } else if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 480
            ] as [CFString: Any]
            image = CGImageSourceCreateThumbnailAtIndex(
                source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary)
        }
        guard let result = image else { return Data() }
        return UIImage(cgImage: result).jpegData(compressionQuality: 0.7) ?? Data()
    }
}
