public struct Transfer: Equatable, Sendable {
    public static let packetID: UInt16 = 85

    public struct Settings: Equatable, Sendable {
        public var title: String?
        public var body: String?
        public var titleVisible: Bool?
        public var bodyVisible: Bool?
        public var cancelText: String?
        public var cancelVisible: Bool?
        public var cancelDelay: Float?

        public init() {}

        init(reading reader: inout BedrockReader) throws {
            title = try reader.optional { try $0.string() }
            body = try reader.optional { try $0.string() }
            titleVisible = try reader.optional { try $0.bool() }
            bodyVisible = try reader.optional { try $0.bool() }
            cancelText = try reader.optional { try $0.string() }
            cancelVisible = try reader.optional { try $0.bool() }
            cancelDelay = try reader.optional { try $0.float32() }
        }

        func append(to bytes: inout [UInt8]) throws {
            try bytes.appendOptional(title) { try $0.appendString($1) }
            try bytes.appendOptional(body) { try $0.appendString($1) }
            bytes.appendOptional(titleVisible) { $0.append($1 ? 1 : 0) }
            bytes.appendOptional(bodyVisible) { $0.append($1 ? 1 : 0) }
            try bytes.appendOptional(cancelText) { try $0.appendString($1) }
            bytes.appendOptional(cancelVisible) { $0.append($1 ? 1 : 0) }
            bytes.appendOptional(cancelDelay) { $0.appendLittleEndian($1.bitPattern) }
        }
    }

    public var settings: Settings? = nil
    public let address: String
    public let port: UInt16
    public let reloadWorld: Bool
    public let gathering: ServerJoinInformation.Gathering?

    public init(
        address: String, port: UInt16, reloadWorld: Bool = false,
        gathering: ServerJoinInformation.Gathering? = nil
    ) {
        self.address = address
        self.port = port
        self.reloadWorld = reloadWorld
        self.gathering = gathering
    }

    public init(decoding packet: BedrockPacket, protocolVersion: Int32 = 2225) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        address = try reader.string()
        port = try reader.littleEndian(UInt16.self)
        reloadWorld = try reader.bool()
        gathering = try reader.optional { try ServerJoinInformation.Gathering(reading: &$0) }
        if protocolVersion >= 2250 { settings = try reader.optional { try Settings(reading: &$0) } }
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(protocolVersion: Int32 = 2225, sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        try payload.appendString(address)
        payload.appendLittleEndian(port)
        payload.append(reloadWorld ? 1 : 0)
        try payload.appendOptional(gathering) { try $1.append(to: &$0) }
        if protocolVersion >= 2250 { try payload.appendOptional(settings) { try $1.append(to: &$0) } }
        guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}
