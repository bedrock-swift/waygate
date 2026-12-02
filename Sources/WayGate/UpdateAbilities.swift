public struct PlayerAbilities: OptionSet, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let build = Self(rawValue: 1 << 0)
    public static let mine = Self(rawValue: 1 << 1)
    public static let doorsAndSwitches = Self(rawValue: 1 << 2)
    public static let openContainers = Self(rawValue: 1 << 3)
    public static let attackPlayers = Self(rawValue: 1 << 4)
    public static let attackMobs = Self(rawValue: 1 << 5)
    public static let operatorCommands = Self(rawValue: 1 << 6)
    public static let teleport = Self(rawValue: 1 << 7)
    public static let invulnerable = Self(rawValue: 1 << 8)
    public static let flying = Self(rawValue: 1 << 9)
    public static let mayFly = Self(rawValue: 1 << 10)
    public static let instantBuild = Self(rawValue: 1 << 11)
    public static let lightning = Self(rawValue: 1 << 12)
    public static let flySpeed = Self(rawValue: 1 << 13)
    public static let walkSpeed = Self(rawValue: 1 << 14)
    public static let muted = Self(rawValue: 1 << 15)
    public static let worldBuilder = Self(rawValue: 1 << 16)
    public static let noClip = Self(rawValue: 1 << 17)
    public static let privilegedBuilder = Self(rawValue: 1 << 18)
    public static let verticalFlySpeed = Self(rawValue: 1 << 19)
}

public struct AbilityData: Equatable, Sendable {
    public struct Layer: Equatable, Sendable {
        public struct Kind: RawRepresentable, Equatable, Sendable {
            public let rawValue: UInt16

            public init(rawValue: UInt16) {
                self.rawValue = rawValue
            }

            public static let customCache = Self(rawValue: 0)
            public static let base = Self(rawValue: 1)
            public static let spectator = Self(rawValue: 2)
            public static let commands = Self(rawValue: 3)
            public static let editor = Self(rawValue: 4)
            public static let loadingScreen = Self(rawValue: 5)
        }

        fileprivate static let wireSize = 22

        public let kind: Kind
        public let abilities: PlayerAbilities
        public let values: PlayerAbilities
        public let flySpeed: Float
        public let verticalFlySpeed: Float
        public let walkSpeed: Float

        public init(
            kind: Kind, abilities: PlayerAbilities, values: PlayerAbilities,
            flySpeed: Float = 0.05, verticalFlySpeed: Float = 1, walkSpeed: Float = 0.1
        ) {
            self.kind = kind
            self.abilities = abilities
            self.values = values
            self.flySpeed = flySpeed
            self.verticalFlySpeed = verticalFlySpeed
            self.walkSpeed = walkSpeed
        }

        fileprivate init(reading reader: inout BedrockReader) throws {
            kind = try Kind(rawValue: reader.littleEndian(UInt16.self))
            abilities = try PlayerAbilities(rawValue: reader.littleEndian(UInt32.self))
            values = try PlayerAbilities(rawValue: reader.littleEndian(UInt32.self))
            flySpeed = try reader.float32()
            verticalFlySpeed = try reader.float32()
            walkSpeed = try reader.float32()
        }

        fileprivate func append(to payload: inout [UInt8]) {
            payload.appendLittleEndian(kind.rawValue)
            payload.appendLittleEndian(abilities.rawValue)
            payload.appendLittleEndian(values.rawValue)
            payload.appendLittleEndian(flySpeed.bitPattern)
            payload.appendLittleEndian(verticalFlySpeed.bitPattern)
            payload.appendLittleEndian(walkSpeed.bitPattern)
        }
    }

    public let uniqueID: Int64
    public let playerPermissions: UInt8
    public let commandPermissions: UInt8
    public let layers: [Layer]

    public init(uniqueID: Int64, playerPermissions: UInt8, commandPermissions: UInt8, layers: [Layer]) {
        self.uniqueID = uniqueID
        self.playerPermissions = playerPermissions
        self.commandPermissions = commandPermissions
        self.layers = layers
    }

    init(reading reader: inout BedrockReader) throws {
        uniqueID = Int64(bitPattern: try reader.littleEndian(UInt64.self))
        playerPermissions = try reader.byte()
        commandPermissions = try reader.byte()
        let count = try reader.varUInt()
        layers = try reader.list(count: count, minimumElementSize: Layer.wireSize, decode: Layer.init(reading:))
    }

    func append(to payload: inout [UInt8]) throws {
        let headerSize = 15 // fixed fields plus max varuint length
        guard payload.count <= BedrockBatch.maximumBytes - headerSize,
              layers.count <= (BedrockBatch.maximumBytes - payload.count - headerSize) / Layer.wireSize else {
            throw BedrockError.limitExceeded
        }
        payload.appendLittleEndian(uniqueID)
        payload.append(playerPermissions)
        payload.append(commandPermissions)
        payload.appendVarUInt(UInt32(layers.count))
        for layer in layers {
            layer.append(to: &payload)
        }
    }
}

public struct UpdateAbilities: Equatable, Sendable {
    public static let packetID: UInt16 = 187
    public let data: AbilityData

    public init(data: AbilityData) {
        self.data = data
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        data = try AbilityData(reading: &reader)
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        try data.append(to: &payload)
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}

public struct RequestAbility: Equatable, Sendable {
    public enum Value: Equatable, Sendable {
        case flag(Bool)
        case speed(Float)
    }

    public static let packetID: UInt16 = 184

    public let ability: Int32
    public let value: Value

    public init(ability: Int32, value: Value) {
        self.ability = ability
        self.value = value
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        var reader = BedrockReader(packet.payload[...])
        ability = try reader.varInt()
        let kind = try reader.byte()
        let flag = try reader.bool()
        let speed = try reader.float32()
        guard reader.isEmpty else { throw BedrockError.malformed }
        switch kind {
        case 1: value = .flag(flag)
        case 2: value = .speed(speed)
        default: throw BedrockError.malformed
        }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        payload.appendVarInt(ability)
        switch value {
        case .flag(let flag):
            payload.append(contentsOf: [1, flag ? 1 : 0])
            payload.appendLittleEndian(UInt32(0))
        case .speed(let speed):
            payload.append(contentsOf: [2, 0])
            payload.appendLittleEndian(speed.bitPattern)
        }
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}
