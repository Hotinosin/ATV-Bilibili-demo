import Foundation

enum SidxParseUtil {
    struct Sidx {
        let timescale: Int
        let firstOffset: Int
        let earliestPresentationTime: Int
        let segments: [SegmentInfo]

        struct SegmentInfo {
            let type: Int
            let size: Int
            let duration: Int
            let sap: Int
            let sap_type: Int
            let sap_delta: Int
        }

        func maxSegmentDuration() -> Int? {
            guard timescale > 0,
                  let duration = segments.map({ Double($0.duration) / Double(timescale) }).max() else { return nil }
            return Int(duration + 1)
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0

        mutating func read(_ count: Int) -> UInt64? {
            guard count <= bytes.count - offset else { return nil }
            var value: UInt64 = 0
            for byte in bytes[offset..<offset + count] { value = (value << 8) | UInt64(byte) }
            offset += count
            return value
        }
    }

    static func processIndexData(data: Data) -> Sidx? {
        var reader = Reader(bytes: Array(data))
        var result: Sidx?
        while reader.offset < reader.bytes.count {
            let start = reader.offset
            guard var size = reader.read(4), let type = reader.read(4) else { return nil }
            if size == 1 {
                guard let extended = reader.read(8) else { return nil }
                size = extended
            } else if size == 0 {
                size = UInt64(reader.bytes.count - start)
            }
            let headerSize = reader.offset - start
            guard size >= UInt64(headerSize), size <= UInt64(reader.bytes.count - start) else { return nil }
            let end = start + Int(size)
            if type == 0x73696478 {
                guard let index = processSIDX(bytes: Array(reader.bytes[reader.offset..<end])) else { return nil }
                result = index
            }
            reader.offset = end
        }
        return result
    }

    private static func processSIDX(bytes: [UInt8]) -> Sidx? {
        var reader = Reader(bytes: bytes)
        guard let version = reader.read(1), version <= 1,
              reader.read(3) != nil, reader.read(4) != nil,
              let scale = reader.read(4), scale > 0,
              let earliest = reader.read(version == 0 ? 4 : 8), let earliestTime = Int(exactly: earliest),
              let first = reader.read(version == 0 ? 4 : 8), let firstOffset = Int(exactly: first),
              reader.read(2) != nil, let count = reader.read(2), count > 0,
              count <= UInt64((bytes.count - reader.offset) / 12) else { return nil }
        var segments: [Sidx.SegmentInfo] = []
        var totalSize = firstOffset
        for _ in 0..<count {
            guard let reference = reader.read(4), reference >> 31 == 0,
                  let duration = reader.read(4), duration > 0,
                  let sap = reader.read(4) else { return nil }
            let size = Int(reference & 0x7fffffff)
            guard size > 0, size <= Int.max - totalSize else { return nil }
            totalSize += size
            segments.append(.init(type: 0, size: size, duration: Int(duration),
                                  sap: Int(sap >> 31), sap_type: Int((sap >> 28) & 7),
                                  sap_delta: Int(sap & 0x0fffffff)))
        }
        return Sidx(timescale: Int(scale), firstOffset: firstOffset,
                    earliestPresentationTime: earliestTime, segments: segments)
    }
}
