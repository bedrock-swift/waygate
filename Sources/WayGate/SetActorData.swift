public enum ActorMetadataValue: Equatable, Sendable {
    case byte(UInt8)
    case short(Int16)
    case int(Int32)
    case float(Float)
    case string(String)
    case compound(NetworkNBT)
    case blockPosition(SIMD3<Int32>)
    case long(Int64)
    case vector(SIMD3<Float>)

    private enum Kind: UInt8 {
        case byte, short, int, float, string, compound, blockPosition, long, vector
    }

    private var kind: Kind {
        switch self {
        case .byte: .byte
        case .short: .short
        case .int: .int
        case .float: .float
        case .string: .string
        case .compound: .compound
        case .blockPosition: .blockPosition
        case .long: .long
        case .vector: .vector
        }
    }

    fileprivate init(reading reader: inout BedrockReader) throws {
        let selector = try reader.varUInt()
        guard let kind = Kind(rawValue: try reader.byte()), selector == UInt32(kind.rawValue) else {
            throw BedrockError.malformed
        }
        self = switch kind {
        case .byte: try .byte(reader.byte())
        case .short: try .short(Int16(bitPattern: reader.littleEndian(UInt16.self)))
        case .int: try .int(reader.varInt())
        case .float: try .float(reader.float32())
        case .string: try .string(reader.string())
        case .compound: try .compound(NetworkNBT(reading: &reader))
        case .blockPosition: try .blockPosition(reader.blockPosition())
        case .long: try .long(reader.varLong())
        case .vector: try .vector(SIMD3(reader.float32(), reader.float32(), reader.float32()))
        }
    }

    fileprivate func append(to payload: inout [UInt8]) throws {
        payload.appendVarUInt(UInt32(kind.rawValue))
        payload.append(kind.rawValue)
        switch self {
        case let .byte(value):
            payload.append(value)
        case let .short(value):
            payload.appendLittleEndian(value)
        case let .int(value):
            payload.appendVarInt(value)
        case let .float(value):
            payload.appendLittleEndian(value.bitPattern)
        case let .string(value):
            try payload.appendString(value)
        case let .compound(value):
            try payload.appendCompound(value)
        case let .blockPosition(value):
            payload.appendBlockPosition(value)
        case let .long(value):
            payload.appendVarLong(value)
        case let .vector(value):
            payload.appendLittleEndian(value.x.bitPattern)
            payload.appendLittleEndian(value.y.bitPattern)
            payload.appendLittleEndian(value.z.bitPattern)
        }
    }
}

public struct ActorProperties: Equatable, Sendable {
    public struct Property<Value: Equatable & Sendable>: Equatable, Sendable {
        public let index: UInt32
        public let value: Value

        public init(index: UInt32, value: Value) {
            self.index = index
            self.value = value
        }
    }

    public let integers: [Property<Int32>]
    public let floats: [Property<Float>]

    public init(integers: [Property<Int32>] = [], floats: [Property<Float>] = []) {
        self.integers = integers
        self.floats = floats
    }

    init(reading reader: inout BedrockReader) throws {
        let integers = try reader.varUInt()
        self.integers = try reader.list(count: integers, minimumElementSize: 2) {
            try .init(index: $0.varUInt(), value: $0.varInt())
        }
        let floats = try reader.varUInt()
        self.floats = try reader.list(count: floats, minimumElementSize: 5) {
            try .init(index: $0.varUInt(), value: $0.float32())
        }
    }

    func append(to payload: inout [UInt8]) throws {
        let budget = BedrockBatch.maximumBytes - payload.count
        guard integers.count <= budget / 2, floats.count <= budget / 5,
              integers.count * 2 + floats.count * 5 <= budget else { throw BedrockError.limitExceeded }
        payload.appendVarUInt(UInt32(integers.count))
        for property in integers {
            payload.appendVarUInt(property.index)
            payload.appendVarInt(property.value)
        }
        payload.appendVarUInt(UInt32(floats.count))
        for property in floats {
            payload.appendVarUInt(property.index)
            payload.appendLittleEndian(property.value.bitPattern)
        }
        guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
    }
}

public struct SetActorData: Equatable, Sendable {
    public static let packetID: UInt16 = 39

    public let runtimeID: UInt64
    public let metadata: [UInt32: ActorMetadataValue]
    public let properties: ActorProperties
    public let tick: UInt64

    public init(
        runtimeID: UInt64, metadata: [UInt32: ActorMetadataValue] = [:],
        properties: ActorProperties = .init(), tick: UInt64 = 0
    ) {
        self.runtimeID = runtimeID
        self.metadata = metadata
        self.properties = properties
        self.tick = tick
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        runtimeID = try reader.varULong()
        metadata = try Self.readMetadata(from: &reader)
        properties = try ActorProperties(reading: &reader)
        tick = try reader.varULong()
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        payload.appendVarULong(runtimeID)
        try Self.appendMetadata(metadata, to: &payload)
        try properties.append(to: &payload)
        payload.appendVarULong(tick)
        guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }

    static func readMetadata(from reader: inout BedrockReader) throws -> [UInt32: ActorMetadataValue] {
        let count = try reader.varUInt()
        guard count <= reader.remaining / 4 else { throw BedrockError.malformed }
        var metadata: [UInt32: ActorMetadataValue] = [:]
        for _ in 0..<count {
            let key = try reader.varUInt()
            metadata[key] = try ActorMetadataValue(reading: &reader)
        }
        return metadata
    }

    static func appendMetadata(_ metadata: [UInt32: ActorMetadataValue], to payload: inout [UInt8]) throws {
        guard metadata.count <= (BedrockBatch.maximumBytes - payload.count) / 4 else {
            throw BedrockError.limitExceeded
        }
        payload.appendVarUInt(UInt32(metadata.count))
        for (key, value) in metadata.sorted(by: { $0.key < $1.key }) {
            payload.appendVarUInt(key)
            try value.append(to: &payload)
            guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        }
    }
}

private extension BedrockReader {
    mutating func varLong() throws -> Int64 {
        let encoded = try varULong()
        return Int64(bitPattern: (encoded >> 1) ^ (0 &- (encoded & 1)))
    }
}

private extension Array where Element == UInt8 {
    mutating func appendVarLong(_ value: Int64) {
        appendVarULong((UInt64(bitPattern: value) << 1) ^ UInt64(bitPattern: value >> 63))
    }
}
