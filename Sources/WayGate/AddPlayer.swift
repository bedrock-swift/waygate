import Foundation

public struct ActorLink: Equatable, Sendable {
    public enum Kind: UInt8, Sendable {
        case remove, rider, passenger
    }

    static let minimumWireSize = 9

    public let riddenID: Int64
    public let riderID: Int64
    public let kind: Kind
    public let immediate: Bool
    public let riderInitiated: Bool
    public let vehicleAngularVelocity: Float

    public init(
        riddenID: Int64, riderID: Int64, kind: Kind, immediate: Bool = false,
        riderInitiated: Bool = false, vehicleAngularVelocity: Float = 0
    ) {
        self.riddenID = riddenID
        self.riderID = riderID
        self.kind = kind
        self.immediate = immediate
        self.riderInitiated = riderInitiated
        self.vehicleAngularVelocity = vehicleAngularVelocity
    }

    init(reading reader: inout BedrockReader) throws {
        riddenID = try reader.varLong()
        riderID = try reader.varLong()
        guard let kind = Kind(rawValue: try reader.byte()) else { throw BedrockError.malformed }
        self.kind = kind
        immediate = try reader.bool()
        riderInitiated = try reader.bool()
        vehicleAngularVelocity = try reader.float32()
    }

    func append(to payload: inout [UInt8]) {
        payload.appendVarLong(riddenID)
        payload.appendVarLong(riderID)
        payload.append(kind.rawValue)
        payload.append(immediate ? 1 : 0)
        payload.append(riderInitiated ? 1 : 0)
        payload.appendLittleEndian(vehicleAngularVelocity.bitPattern)
    }
}

public struct AddPlayer: Equatable, Sendable {
    public struct BlockPassenger: Equatable, Sendable {
        public enum Pose: UInt8, Sendable {
            case standing, riding, laying
        }

        public let position: SIMD3<Int32>
        public let offset: SIMD3<Float>
        public let rotation: Float
        public let rotationLimit: Float
        public let pose: Pose
        public var blockType: UInt64 = 0
        public var packID: UUID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

        public init(
            position: SIMD3<Int32>, offset: SIMD3<Float>, rotation: Float,
            rotationLimit: Float, pose: Pose
        ) {
            self.position = position
            self.offset = offset
            self.rotation = rotation
            self.rotationLimit = rotationLimit
            self.pose = pose
        }

        fileprivate init(reading reader: inout BedrockReader, protocolVersion: Int32) throws {
            position = try reader.blockPosition()
            offset = try SIMD3(reader.float32(), reader.float32(), reader.float32())
            rotation = try reader.float32()
            rotationLimit = try reader.float32()
            guard let pose = Pose(rawValue: try reader.byte()) else { throw BedrockError.malformed }
            self.pose = pose
            if protocolVersion >= 2250 { blockType = try reader.littleEndian(UInt64.self) }
            if protocolVersion >= 2259 { packID = try reader.uuid() }
        }

        fileprivate func append(to payload: inout [UInt8], protocolVersion: Int32) {
            payload.appendBlockPosition(position)
            payload.appendLittleEndian(offset.x.bitPattern)
            payload.appendLittleEndian(offset.y.bitPattern)
            payload.appendLittleEndian(offset.z.bitPattern)
            payload.appendLittleEndian(rotation.bitPattern)
            payload.appendLittleEndian(rotationLimit.bitPattern)
            payload.append(pose.rawValue)
            if protocolVersion >= 2250 { payload.appendLittleEndian(blockType) }
            if protocolVersion >= 2259 { payload.appendUUID(packID) }
        }
    }

    public static let packetID: UInt16 = 12

    public let id: UUID
    public let username: String
    public let runtimeID: UInt64
    public let platformChatID: String
    public let position: SIMD3<Float>
    public let velocity: SIMD3<Float>
    public let pitch: Float
    public let yaw: Float
    public let headYaw: Float
    public let heldItem: ItemInstance
    public let gameType: Int32
    public let metadata: [UInt32: ActorMetadataValue]
    public let properties: ActorProperties
    public let abilities: AbilityData
    public let links: [ActorLink]
    public let blockPassenger: BlockPassenger?
    public let deviceID: String
    public let buildPlatform: Int32

    public init(
        id: UUID, username: String, runtimeID: UInt64, platformChatID: String = "",
        position: SIMD3<Float>, velocity: SIMD3<Float> = .zero, pitch: Float = 0,
        yaw: Float = 0, headYaw: Float = 0, heldItem: ItemInstance = .empty,
        gameType: Int32 = 0, metadata: [UInt32: ActorMetadataValue] = [:],
        properties: ActorProperties = .init(), abilities: AbilityData,
        links: [ActorLink] = [], blockPassenger: BlockPassenger? = nil,
        deviceID: String = "", buildPlatform: Int32 = 0
    ) {
        self.id = id
        self.username = username
        self.runtimeID = runtimeID
        self.platformChatID = platformChatID
        self.position = position
        self.velocity = velocity
        self.pitch = pitch
        self.yaw = yaw
        self.headYaw = headYaw
        self.heldItem = heldItem
        self.gameType = gameType
        self.metadata = metadata
        self.properties = properties
        self.abilities = abilities
        self.links = links
        self.blockPassenger = blockPassenger
        self.deviceID = deviceID
        self.buildPlatform = buildPlatform
    }

    public init(decoding packet: BedrockPacket, protocolVersion: Int32 = 2225) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        id = try reader.uuid()
        username = try reader.string()
        runtimeID = try reader.varULong()
        platformChatID = try reader.string()
        position = try SIMD3(reader.float32(), reader.float32(), reader.float32())
        velocity = try SIMD3(reader.float32(), reader.float32(), reader.float32())
        pitch = try reader.float32()
        yaw = try reader.float32()
        headYaw = try reader.float32()
        heldItem = try ItemInstance(reading: &reader)
        gameType = try reader.varInt()
        metadata = try SetActorData.readMetadata(from: &reader)
        properties = try ActorProperties(reading: &reader)
        abilities = try AbilityData(reading: &reader)
        let linkCount = try reader.varUInt()
        links = try reader.list(count: linkCount, minimumElementSize: ActorLink.minimumWireSize, decode: ActorLink.init(reading:))
        blockPassenger = try reader.optional { try BlockPassenger(reading: &$0, protocolVersion: protocolVersion) }
        deviceID = try reader.string()
        buildPlatform = Int32(bitPattern: try reader.littleEndian(UInt32.self))
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(protocolVersion: Int32 = 2225, sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        payload.appendUUID(id)
        try payload.appendString(username)
        payload.appendVarULong(runtimeID)
        try payload.appendString(platformChatID)
        for value in [position.x, position.y, position.z, velocity.x, velocity.y, velocity.z, pitch, yaw, headYaw] {
            payload.appendLittleEndian(value.bitPattern)
        }
        try heldItem.append(to: &payload)
        payload.appendVarInt(gameType)
        try SetActorData.appendMetadata(metadata, to: &payload)
        try properties.append(to: &payload)
        try abilities.append(to: &payload)
        guard links.count <= (BedrockBatch.maximumBytes - payload.count) / ActorLink.minimumWireSize else {
            throw BedrockError.limitExceeded
        }
        payload.appendVarUInt(UInt32(links.count))
        for link in links {
            link.append(to: &payload)
            guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        }
        payload.appendOptional(blockPassenger) { $1.append(to: &$0, protocolVersion: protocolVersion) }
        try payload.appendString(deviceID)
        payload.appendLittleEndian(buildPlatform)
        guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}
