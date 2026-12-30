import Foundation

enum LocalAddress {
    /// The phone's address on Wi-Fi, or on its own personal hotspot.
    static func current() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }

        var found: [String: String] = [:]
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = item.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(cString: host)
            if !text.hasPrefix("169.254.") {
                found[String(cString: item.pointee.ifa_name)] = text
            }
        }
        if let wifi = found["en0"] { return wifi }
        let other = found.keys.sorted().first { $0.hasPrefix("en") || $0.hasPrefix("bridge") }
        return other.flatMap { found[$0] }
    }
}
