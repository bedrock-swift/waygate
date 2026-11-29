import Foundation

public struct PlayerSkinData: Equatable, Sendable {
    public let bytes: [UInt8]

    public init(bytes: [UInt8]) throws {
        guard bytes.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(bytes[...])
        try self.init(reading: &reader)
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    fileprivate init(reading reader: inout BedrockReader) throws {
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

public struct PlayerList: Equatable, Sendable {
    public struct Player: Equatable, Sendable {
        public let id: UUID
        public let entityUniqueID: Int64
        public let username: String
        public let xuid: String
        public let playFabID: String
        public let platformChatID: String
        public let buildPlatform: Int32
        public let skin: PlayerSkinData
        public let teacher: Bool
        public let host: Bool
        public let subClient: Bool
        public let colour: UInt32

        public init(
            id: UUID, entityUniqueID: Int64, username: String, xuid: String, playFabID: String = "",
            platformChatID: String = "", buildPlatform: Int32, skin: PlayerSkinData,
            teacher: Bool = false, host: Bool = false, subClient: Bool = false, colour: UInt32 = 0
        ) {
            self.id = id
            self.entityUniqueID = entityUniqueID
            self.username = username
            self.xuid = xuid
            self.playFabID = playFabID
            self.platformChatID = platformChatID
            self.buildPlatform = buildPlatform
            self.skin = skin
            self.teacher = teacher
            self.host = host
            self.subClient = subClient
            self.colour = colour
        }

        fileprivate init(id: UUID, reading reader: inout BedrockReader) throws {
            self.id = id
            let encoded = try reader.varULong()
            entityUniqueID = Int64(bitPattern: (encoded >> 1) ^ (0 &- (encoded & 1)))
            username = try reader.string()
            xuid = try reader.string()
            playFabID = try reader.string()
            platformChatID = try reader.string()
            buildPlatform = Int32(bitPattern: try reader.littleEndian(UInt32.self))
            skin = try PlayerSkinData(reading: &reader)
            teacher = try reader.bool()
            host = try reader.bool()
            subClient = try reader.bool()
            colour = try reader.littleEndian(UInt32.self)
        }

        fileprivate func append(to bytes: inout [UInt8]) throws {
            bytes.appendUUID(id)
            let encoded = (UInt64(bitPattern: entityUniqueID) << 1) ^ UInt64(bitPattern: entityUniqueID >> 63)
            bytes.appendVarULong(encoded)
            try bytes.appendString(username)
            try bytes.appendString(xuid)
            try bytes.appendString(playFabID)
            try bytes.appendString(platformChatID)
            bytes.appendLittleEndian(buildPlatform)
            bytes.append(contentsOf: skin.bytes)
            bytes.append(teacher ? 1 : 0)
            bytes.append(host ? 1 : 0)
            bytes.append(subClient ? 1 : 0)
            bytes.appendLittleEndian(colour)
        }
    }

    public enum Entry: Equatable, Sendable {
        case add(Player)
        case remove(UUID)
    }

    public static let packetID: UInt16 = 63
    public let entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        let count = try reader.varUInt()
        entries = try reader.list(count: count, minimumElementSize: 18) {
            let variant = try $0.varUInt()
            _ = try $0.byte() // legacy action
            let id = try $0.uuid()
            switch variant {
            case 0: return .remove(id)
            case 1: return .add(try Player(id: id, reading: &$0))
            default: throw BedrockError.malformed
            }
        }
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        guard entries.count <= BedrockBatch.maximumBytes / 18 else { throw BedrockError.limitExceeded }
        var payload: [UInt8] = []
        payload.appendVarUInt(UInt32(entries.count))
        for entry in entries {
            switch entry {
            case .add(let player):
                payload += [1, 0]
                try player.append(to: &payload)
            case .remove(let id):
                payload += [0, 1]
                payload.appendUUID(id)
            }
            guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        }
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}
