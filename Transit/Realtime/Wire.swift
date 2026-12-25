import Foundation

/// A bounds-checked protobuf reader for the wire types GTFS-Realtime uses.
struct Wire {
    enum Failure: Error { case malformed }

    struct Tag {
        let field: Int
        let wire: Int
    }

    let bytes: [UInt8]
    var offset = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    mutating func tag() throws -> Tag? {
        guard offset < bytes.count else { return nil }
        let key = try varint()
        let field = key >> 3
        guard field > 0, field <= UInt64(Int32.max) else { throw Failure.malformed }
        return Tag(field: Int(field), wire: Int(key & 7))
    }

    mutating func varint() throws -> UInt64 {
        var value: UInt64 = 0
        for shift in stride(from: 0, to: 70, by: 7) {
            guard offset < bytes.count else { throw Failure.malformed }
            let byte = bytes[offset]
            offset += 1
            guard shift != 63 || byte <= 1 else { throw Failure.malformed }
            value |= UInt64(byte & 0x7F) << UInt64(shift)
            if byte & 0x80 == 0 { return value }
        }
        throw Failure.malformed
    }

    mutating func chunk() throws -> [UInt8] {
        let length = try varint()
        guard length <= UInt64(bytes.count - offset) else { throw Failure.malformed }
        let end = offset + Int(length)
        let chunk = Array(bytes[offset..<end])
        offset = end
        return chunk
    }

    mutating func skip(_ wire: Int) throws {
        switch wire {
        case 0: _ = try varint()
        case 1: try advance(8)
        case 2: _ = try chunk()
        case 5: try advance(4)
        default: throw Failure.malformed
        }
    }

    private mutating func advance(_ count: Int) throws {
        guard count <= bytes.count - offset else { throw Failure.malformed }
        offset += count
    }
}
