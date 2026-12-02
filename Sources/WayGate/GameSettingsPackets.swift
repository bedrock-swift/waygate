public struct SetDifficulty: Equatable, Sendable {
    public static let packetID: UInt16 = 60
    public let difficulty: UInt32

    public init(difficulty: UInt32) {
        self.difficulty = difficulty
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        var reader = BedrockReader(packet.payload[...])
        difficulty = try reader.varUInt()
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        payload.appendVarUInt(difficulty)
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}

public struct SetPlayerGameType: Equatable, Sendable {
    public static let packetID: UInt16 = 62
    public let gameType: Int32

    public init(gameType: Int32) {
        self.gameType = gameType
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        var reader = BedrockReader(packet.payload[...])
        gameType = try reader.varInt()
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        payload.appendVarInt(gameType)
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}

public struct UpdatePlayerGameType: Equatable, Sendable {
    public static let packetID: UInt16 = 151

    public let gameType: Int32
    public let uniqueID: Int64
    public let tick: UInt64

    public init(gameType: Int32, uniqueID: Int64, tick: UInt64 = 0) {
        self.gameType = gameType
        self.uniqueID = uniqueID
        self.tick = tick
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        var reader = BedrockReader(packet.payload[...])
        gameType = try reader.varInt()
        uniqueID = try reader.varLong()
        tick = try reader.varULong()
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        payload.appendVarInt(gameType)
        payload.appendVarLong(uniqueID)
        payload.appendVarULong(tick)
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}

public struct UpdateAdventureSettings: Equatable, Sendable {
    public static let packetID: UInt16 = 188

    public let noPlayerAttacksOnMobs: Bool
    public let noMobAttacksOnPlayers: Bool
    public let immutableWorld: Bool
    public let showNameTags: Bool
    public let autoJump: Bool

    public init(
        noPlayerAttacksOnMobs: Bool = false, noMobAttacksOnPlayers: Bool = false,
        immutableWorld: Bool = false, showNameTags: Bool = true, autoJump: Bool = false
    ) {
        self.noPlayerAttacksOnMobs = noPlayerAttacksOnMobs
        self.noMobAttacksOnPlayers = noMobAttacksOnPlayers
        self.immutableWorld = immutableWorld
        self.showNameTags = showNameTags
        self.autoJump = autoJump
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        var reader = BedrockReader(packet.payload[...])
        noPlayerAttacksOnMobs = try reader.bool()
        noMobAttacksOnPlayers = try reader.bool()
        immutableWorld = try reader.bool()
        showNameTags = try reader.bool()
        autoJump = try reader.bool()
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        let payload: [UInt8] = [
            noPlayerAttacksOnMobs ? 1 : 0, noMobAttacksOnPlayers ? 1 : 0, immutableWorld ? 1 : 0,
            showNameTags ? 1 : 0, autoJump ? 1 : 0
        ]
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}
