public struct RequestNetworkSettings: Equatable, Sendable {
    public static let packetID: UInt16 = 193
    public let protocolVersion: Int32

    public init(protocolVersion: Int32) {
        self.protocolVersion = protocolVersion
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        var reader = BedrockReader(packet.payload[...])
        protocolVersion = try reader.protocolVersion()
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet() throws -> BedrockPacket {
        var payload: [UInt8] = []
        payload.appendBigEndian(protocolVersion)
        return try BedrockPacket(id: Self.packetID, payload: payload)
    }
}

public struct NetworkSettings: Equatable, Sendable {
    public enum Compression: UInt16, Sendable {
        case zlib = 0
        case snappy = 1
        case none = 0xffff
    }

    public static let packetID: UInt16 = 143
    public let compressionThreshold: UInt16
    public let compression: Compression
    public let clientThrottle: Bool
    public let clientThrottleThreshold: UInt8
    public let clientThrottleScalar: Float
    public let recoveryProfile: UInt8

    public init(
        compressionThreshold: UInt16, compression: Compression, clientThrottle: Bool = false,
        clientThrottleThreshold: UInt8 = 0, clientThrottleScalar: Float = 0, recoveryProfile: UInt8 = 0
    ) {
        self.compressionThreshold = compressionThreshold
        self.compression = compression
        self.clientThrottle = clientThrottle
        self.clientThrottleThreshold = clientThrottleThreshold
        self.clientThrottleScalar = clientThrottleScalar
        self.recoveryProfile = recoveryProfile
    }

    public init(decoding packet: BedrockPacket, protocolVersion: Int32 = 2225) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        var reader = BedrockReader(packet.payload[...])
        compressionThreshold = try reader.littleEndian(UInt16.self)
        guard let compression = Compression(rawValue: try reader.littleEndian(UInt16.self)) else {
            throw BedrockError.malformed
        }
        self.compression = compression
        clientThrottle = try reader.bool()
        clientThrottleThreshold = try reader.byte()
        clientThrottleScalar = Float(bitPattern: try reader.littleEndian(UInt32.self))
        recoveryProfile = protocolVersion >= 2259 ? try reader.byte() : 0
        guard recoveryProfile <= 2 else { throw BedrockError.malformed }
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(protocolVersion: Int32 = 2225) throws -> BedrockPacket {
        var payload: [UInt8] = []
        payload.appendLittleEndian(compressionThreshold)
        payload.appendLittleEndian(compression.rawValue)
        payload.append(clientThrottle ? 1 : 0)
        payload.append(clientThrottleThreshold)
        payload.appendLittleEndian(clientThrottleScalar.bitPattern)
        if protocolVersion >= 2259 {
            guard recoveryProfile <= 2 else { throw BedrockError.malformed }
            payload.append(recoveryProfile)
        }
        return try BedrockPacket(id: Self.packetID, payload: payload)
    }
}
