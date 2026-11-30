import Foundation

public struct PlayerSkinData: Equatable, Sendable {
    public let bytes: [UInt8]

    public init(bytes: [UInt8]) throws {
        guard bytes.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(bytes[...])
        try self.init(reading: &reader)
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    init(reading reader: inout BedrockReader) throws {
        let start = reader.unreadBytes
        _ = try reader.string()
        _ = try reader.varBytes()
        try Self.readImage(&reader)
        try Self.readList(&reader, minimumSize: 15) { animation in
            try Self.readImage(&animation)
            _ = try animation.varUInt()
            _ = try animation.read(4)
            _ = try animation.varUInt()
        }
        try Self.readImage(&reader)
        for _ in 0..<3 { _ = try reader.varBytes() }
        for _ in 0..<2 { _ = try reader.string() }
        _ = try reader.byte()
        _ = try reader.read(4)
        try Self.readList(&reader, minimumSize: 23) { piece in
            _ = try piece.string()
            _ = try piece.read(20)
            _ = try piece.bool()
            _ = try piece.string()
        }
        try Self.readList(&reader, minimumSize: 17) { tint in
            _ = try tint.string()
            _ = try tint.read(16)
        }
        for _ in 0..<5 { _ = try reader.bool() }
        switch try reader.string().lowercased() {
        case "unset", "true", "false": break
        default: throw BedrockError.malformed
        }
        _ = try reader.string()
        bytes = Array(start.prefix(start.count - reader.remaining))
    }

    private static func readImage(_ reader: inout BedrockReader) throws {
        let width = UInt64(try reader.littleEndian(UInt32.self))
        let height = UInt64(try reader.littleEndian(UInt32.self))
        let pixels = try reader.varBytes()
        guard pixels.count.isMultiple(of: 4), width * height == UInt64(pixels.count / 4) else {
            throw BedrockError.malformed
        }
    }

    private static func readList(
        _ reader: inout BedrockReader, minimumSize: Int, element: (inout BedrockReader) throws -> Void
    ) throws {
        let count = try reader.varUInt()
        guard count <= reader.remaining / minimumSize else { throw BedrockError.malformed }
        for _ in 0..<count { try element(&reader) }
    }
}

public struct PlayerSkin: Equatable, Sendable {
    public static let packetID: UInt16 = 93

    public let id: UUID
    public let skin: PlayerSkinData
    public let newSkinName: String
    public let oldSkinName: String

    public init(id: UUID, skin: PlayerSkinData, newSkinName: String = "", oldSkinName: String = "") {
        self.id = id
        self.skin = skin
        self.newSkinName = newSkinName
        self.oldSkinName = oldSkinName
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        id = try reader.uuid()
        skin = try PlayerSkinData(reading: &reader)
        newSkinName = try reader.string()
        oldSkinName = try reader.string()
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        payload.appendUUID(id)
        payload.append(contentsOf: skin.bytes)
        try payload.appendString(newSkinName)
        try payload.appendString(oldSkinName)
        guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}
