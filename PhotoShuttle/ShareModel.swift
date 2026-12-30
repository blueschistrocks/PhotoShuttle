import Foundation
import Network
import PhotosUI
import SwiftUI

@MainActor
final class ShareModel: ObservableObject {
    @Published private(set) var files: [SharedFile] = []
    @Published private(set) var status: ShareServer.Status = .stopped
    @Published private(set) var code = ""
    @Published private(set) var address: String?
    @Published private(set) var progress: (done: Int, total: Int)?
    @Published var problem: String?

    private var server: ShareServer?
    private let monitor = NWPathMonitor()

    init() {
        PhotoImporter.clearFolder()
        server = ShareServer(
            onStatus: { [weak self] status in
                Task { @MainActor [weak self] in self?.status = status }
            },
            onCode: { [weak self] code in
                Task { @MainActor [weak self] in self?.code = code }
            }
        )
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor [weak self] in self?.address = LocalAddress.current() }
        }
        monitor.start(queue: DispatchQueue(label: "photoshuttle.network"))
    }

    /// What to type into the computer's browser, once everything is ready.
    var webAddress: String? {
        guard case .running(let port) = status, let address else { return nil }
        return "http://\(address):\(port)"
    }

    func start() {
        address = LocalAddress.current()
        server?.start()
    }

    func stop() {
        server?.stop()
    }

    func add(_ results: [PHPickerResult], convertToJPEG: Bool) async {
        guard !results.isEmpty, progress == nil else { return }
        var failed = 0
        for (index, result) in results.enumerated() {
            progress = (index, results.count)
            do {
                let file = try await PhotoImporter.load(result.itemProvider, convertToJPEG: convertToJPEG)
                files.append(withUniqueName(file))
                server?.setFiles(files)
            } catch {
                failed += 1
            }
        }
        progress = nil
        if failed > 0 {
            problem = "\(failed) of \(results.count) couldn't be added. If they're stored in iCloud, check your connection, and make sure the iPhone has free space."
        }
    }

    func remove(_ file: SharedFile) {
        files.removeAll { $0.id == file.id }
        server?.setFiles(files)
        try? FileManager.default.removeItem(at: file.url)
    }

    func removeAll() {
        files = []
        server?.setFiles([])
        PhotoImporter.clearFolder()
    }

    /// Two photos can share a name, so the second becomes "IMG_0001 (2).jpg".
    private func withUniqueName(_ file: SharedFile) -> SharedFile {
        let taken = Set(files.map { $0.name.lowercased() })
        guard taken.contains(file.name.lowercased()) else { return file }
        let base = (file.name as NSString).deletingPathExtension
        let fileExtension = (file.name as NSString).pathExtension
        var number = 2
        while taken.contains("\(base) (\(number)).\(fileExtension)".lowercased()) { number += 1 }
        return SharedFile(id: file.id, name: "\(base) (\(number)).\(fileExtension)", url: file.url,
                          size: file.size, crc: file.crc, isVideo: file.isVideo, mime: file.mime,
                          thumbnail: file.thumbnail)
    }
}
