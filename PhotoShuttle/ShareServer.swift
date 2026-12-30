import Foundation
import Network

/// A small web server that lets a computer on the same network download the chosen files.
/// All mutable state is touched only on `queue`.
final class ShareServer: @unchecked Sendable {
    enum Status: Equatable, Sendable {
        case stopped
        case starting
        case running(port: UInt16)
        case failed(String)
    }

    private struct Request {
        let method: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
    }

    private struct FileInfo: Encodable {
        let id: String
        let name: String
        let size: Int64
        let isVideo: Bool
    }

    private struct FileList: Encodable {
        let maxZipSize: Int64
        let files: [FileInfo]
    }

    private let queue = DispatchQueue(label: "photoshuttle.server")
    private let onStatus: @Sendable (Status) -> Void
    private let onCode: @Sendable (String) -> Void

    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var files: [SharedFile] = []
    private var code = ShareServer.newCode()
    private var session = UUID().uuidString
    private var wrongGuesses = 0
    private var listenerWasReady = false

    init(onStatus: @escaping @Sendable (Status) -> Void,
         onCode: @escaping @Sendable (String) -> Void) {
        self.onStatus = onStatus
        self.onCode = onCode
    }

    // MARK: Control

    func start() {
        queue.async {
            guard self.listener == nil else { return }
            self.onCode(self.code)
            self.onStatus(.starting)
            self.listen(on: [8080, 8081, 8090, 0])
        }
    }

    func stop() {
        queue.async {
            self.listener?.stateUpdateHandler = nil
            self.listener?.cancel()
            self.listener = nil
            self.connections.values.forEach { $0.cancel() }
            self.connections.removeAll()
            self.onStatus(.stopped)
        }
    }

    func setFiles(_ newFiles: [SharedFile]) {
        queue.async { self.files = newFiles }
    }

    private static func newCode() -> String {
        String(format: "%06d", Int.random(in: 0...999_999))
    }

    /// Tries each port in turn. Port 0 means "any free port".
    private func listen(on ports: [UInt16]) {
        guard let first = ports.first else {
            listener = nil
            onStatus(.failed("Couldn't start sharing. Close the app and open it again."))
            return
        }
        let remaining = Array(ports.dropFirst())
        let port = first == 0 ? NWEndpoint.Port.any : (NWEndpoint.Port(rawValue: first) ?? .any)
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true

        guard let newListener = try? NWListener(using: parameters, on: port) else {
            listen(on: remaining)
            return
        }
        listener = newListener
        listenerWasReady = false

        newListener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
            guard let self, let newListener, self.listener === newListener else { return }
            switch state {
            case .ready:
                self.listenerWasReady = true
                self.onStatus(.running(port: newListener.port?.rawValue ?? first))
            case .failed:
                newListener.cancel()
                self.listener = nil
                if self.listenerWasReady {
                    self.onStatus(.failed("Sharing stopped. Tap Try again."))
                } else {
                    self.listen(on: remaining)
                }
            default:
                break
            }
        }
        newListener.start(queue: queue)
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.connections[key]?.cancel()
                self?.connections[key] = nil
            default:
                break
            }
        }
        connection.start(queue: queue)
        readRequest(from: connection, buffer: Data())
    }

    private func readRequest(from connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }

            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                if let request = Self.parse(head) {
                    self.respond(to: request, on: connection)
                } else {
                    self.sendText("Bad request", status: "400 Bad Request", on: connection)
                }
            } else if isComplete || error != nil || buffer.count > 32_768 {
                connection.cancel()
            } else {
                self.readRequest(from: connection, buffer: buffer)
            }
        }
    }

    private static func parse(_ head: String) -> Request? {
        let lines = head.components(separatedBy: "\r\n")
        let start = lines[0].components(separatedBy: " ")
        guard start.count >= 2, let url = URLComponents(string: start[1]) else { return nil }

        var query: [String: String] = [:]
        for item in url.queryItems ?? [] { query[item.name] = item.value ?? "" }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon]).lowercased()
            headers[name] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        return Request(method: start[0], path: url.path, query: query, headers: headers)
    }

    // MARK: Responses

    private func respond(to request: Request, on connection: NWConnection) {
        // Wi-Fi, USB or personal hotspot only. Never serve over the mobile network.
        if connection.currentPath?.usesInterfaceType(.cellular) == true {
            connection.cancel()
            return
        }

        switch (request.method, request.path) {
        case ("GET", "/"):
            guard let url = Bundle.main.url(forResource: "web", withExtension: "html"),
                  let page = try? Data(contentsOf: url) else {
                sendText("Page missing", status: "500 Internal Server Error", on: connection)
                return
            }
            send(page, type: "text/html; charset=utf-8", on: connection)
            return
        case ("POST", "/api/login"):
            logIn(request, on: connection)
            return
        default:
            break
        }

        guard isLoggedIn(request) else {
            sendText("Enter the code first", status: "401 Unauthorized", on: connection)
            return
        }
        guard request.method == "GET" else {
            sendText("Not allowed", status: "405 Method Not Allowed", on: connection)
            return
        }

        if request.path == "/api/files" {
            let list = FileList(maxZipSize: ZipBuilder.maxTotalSize, files: files.map {
                FileInfo(id: $0.id, name: $0.name, size: $0.size, isVideo: $0.isVideo)
            })
            send((try? JSONEncoder().encode(list)) ?? Data(), type: "application/json", on: connection)
        } else if request.path == "/photos.zip" {
            sendZip(request, on: connection)
        } else if let file = file(in: request.path, prefix: "/thumb/") {
            send(file.thumbnail, type: "image/jpeg", on: connection)
        } else if let file = file(in: request.path, prefix: "/file/") {
            send([.file(file.url)], length: file.size, type: file.mime,
                 headers: [Self.attachment(file.name)], on: connection)
        } else {
            sendText("Not found", status: "404 Not Found", on: connection)
        }
    }

    private func logIn(_ request: Request, on connection: NWConnection) {
        if request.headers["x-code"] == code {
            wrongGuesses = 0
            sendText("OK", headers: ["Set-Cookie: session=\(session); Path=/; HttpOnly; SameSite=Strict"],
                     on: connection)
            return
        }
        wrongGuesses += 1
        if wrongGuesses >= 8 {
            // Too many guesses: replace the code so it can't be worked out.
            wrongGuesses = 0
            code = Self.newCode()
            onCode(code)
        }
        sendText("Wrong code", status: "403 Forbidden", on: connection)
    }

    private func isLoggedIn(_ request: Request) -> Bool {
        let cookies = (request.headers["cookie"] ?? "").components(separatedBy: ";")
        return cookies.contains { $0.trimmingCharacters(in: .whitespaces) == "session=\(session)" }
    }

    private func file(in path: String, prefix: String) -> SharedFile? {
        guard path.hasPrefix(prefix) else { return nil }
        let id = String(path.dropFirst(prefix.count))
        return files.first { $0.id == id }
    }

    private func sendZip(_ request: Request, on connection: NWConnection) {
        var chosen = files
        if let ids = request.query["ids"] {
            let wanted = Set(ids.components(separatedBy: ","))
            chosen = files.filter { wanted.contains($0.id) }
        }
        guard !chosen.isEmpty, ZipBuilder.fits(chosen) else {
            sendText("Nothing to download, or too large for one ZIP", status: "400 Bad Request", on: connection)
            return
        }
        let zip = ZipBuilder.build(chosen)
        send(zip.parts, length: zip.length, type: "application/zip",
             headers: [Self.attachment("iPhone photos.zip")], on: connection)
    }

    private static func attachment(_ name: String) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._")
        let encoded = name.addingPercentEncoding(withAllowedCharacters: safe) ?? "photo"
        return "Content-Disposition: attachment; filename*=UTF-8''\(encoded)"
    }

    private func sendText(_ text: String, status: String = "200 OK", headers: [String] = [],
                          on connection: NWConnection) {
        send(Data(text.utf8), status: status, type: "text/plain; charset=utf-8", headers: headers, on: connection)
    }

    private func send(_ body: Data, status: String = "200 OK", type: String, headers: [String] = [],
                      on connection: NWConnection) {
        send([.data(body)], length: Int64(body.count), status: status, type: type, headers: headers, on: connection)
    }

    private func send(_ parts: [BodyPart], length: Int64, status: String = "200 OK", type: String,
                      headers: [String] = [], on connection: NWConnection) {
        var lines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(type)",
            "Content-Length: \(length)",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
            "X-Frame-Options: DENY",
            "Connection: close"
        ]
        lines += headers
        let head = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        sendNext([.data(head)] + parts, index: 0, on: connection)
    }

    private func sendNext(_ parts: [BodyPart], index: Int, on connection: NWConnection) {
        guard index < parts.count else {
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                            completion: .contentProcessed { _ in connection.cancel() })
            return
        }
        switch parts[index] {
        case .data(let data):
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                if error != nil {
                    connection.cancel()
                } else {
                    self?.sendNext(parts, index: index + 1, on: connection)
                }
            })
        case .file(let url):
            guard let handle = try? FileHandle(forReadingFrom: url) else {
                connection.cancel()
                return
            }
            stream(handle, on: connection) { [weak self] in
                self?.sendNext(parts, index: index + 1, on: connection)
            }
        }
    }

    /// Sends a file a piece at a time so large videos never have to fit in memory.
    private func stream(_ handle: FileHandle, on connection: NWConnection, done: @escaping () -> Void) {
        let piece: Data?
        do {
            piece = try handle.read(upToCount: 262_144)
        } catch {
            try? handle.close()
            connection.cancel()
            return
        }
        guard let chunk = piece, !chunk.isEmpty else {
            try? handle.close()
            done()
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            if error != nil {
                try? handle.close()
                connection.cancel()
            } else {
                self?.stream(handle, on: connection, done: done)
            }
        })
    }
}
