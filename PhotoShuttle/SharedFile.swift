import Foundation

/// One photo or video that computers are allowed to download.
struct SharedFile: Identifiable, Sendable {
    let id: String
    let name: String
    let url: URL
    let size: Int64
    let crc: UInt32
    let isVideo: Bool
    let mime: String
    let thumbnail: Data
}
