import Foundation

/// A piece of a response: bytes in memory, or a file streamed from disk.
enum BodyPart {
    case data(Data)
    case file(URL)
}

/// Lays out an uncompressed ZIP so it can be streamed without building it on disk.
enum ZipBuilder {
    /// Plain ZIP files can't pass 4 GB, so larger sets are downloaded one by one.
    static let maxTotalSize: Int64 = 4_000_000_000
    static let maxCount = 60_000

    static func fits(_ files: [SharedFile]) -> Bool {
        files.count <= maxCount && files.reduce(Int64(0)) { $0 + $1.size } <= maxTotalSize
    }

    static func build(_ files: [SharedFile], date: Date = Date()) -> (parts: [BodyPart], length: Int64) {
        let (time, day) = dosDateTime(date)
        var parts: [BodyPart] = []
        var central = Data()
        var offset: Int64 = 0

        for file in files {
            let name = Data(file.name.utf8)

            var shared = Data()              // Fields common to both headers
            shared.append16(20)              // Version needed
            shared.append16(0x0800)          // Names are UTF-8
            shared.append16(0)               // Stored, not compressed
            shared.append16(time)
            shared.append16(day)
            shared.append32(file.crc)
            shared.append32(UInt32(file.size))
            shared.append32(UInt32(file.size))
            shared.append16(UInt16(name.count))
            shared.append16(0)               // No extra field

            var local = Data()
            local.append32(0x04034b50)
            local.append(shared)
            local.append(name)

            central.append32(0x02014b50)
            central.append16(20)             // Version made by
            central.append(shared)
            central.append16(0)              // Comment length
            central.append16(0)              // Disk number
            central.append16(0)              // Internal attributes
            central.append32(0)              // External attributes
            central.append32(UInt32(offset))
            central.append(name)

            parts.append(.data(local))
            parts.append(.file(file.url))
            offset += Int64(local.count) + file.size
        }

        var end = Data()
        end.append32(0x06054b50)
        end.append16(0)
        end.append16(0)
        end.append16(UInt16(files.count))
        end.append16(UInt16(files.count))
        end.append32(UInt32(central.count))
        end.append32(UInt32(offset))
        end.append16(0)

        let length = offset + Int64(central.count) + Int64(end.count)
        parts.append(.data(central))
        parts.append(.data(end))
        return (parts, length)
    }

    private static func dosDateTime(_ date: Date) -> (UInt16, UInt16) {
        let c = Calendar(identifier: .gregorian)
            .dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let hour = c.hour ?? 0
        let minute = c.minute ?? 0
        let second = c.second ?? 0
        let year = max(0, (c.year ?? 1980) - 1980)
        let month = c.month ?? 1
        let day = c.day ?? 1
        let time = UInt16((hour << 11) | (minute << 5) | (second / 2))
        let dosDay = UInt16((year << 9) | (month << 5) | day)
        return (time, dosDay)
    }
}

extension Data {
    mutating func append16(_ value: UInt16) {
        append(UInt8(value & 0xff))
        append(UInt8(value >> 8))
    }

    mutating func append32(_ value: UInt32) {
        append16(UInt16(value & 0xffff))
        append16(UInt16(value >> 16))
    }
}
