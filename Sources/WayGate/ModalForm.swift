public struct ModalFormRequest: Equatable, Sendable {
    public static let packetID: UInt16 = 100

    public let formID: UInt32
    public let formData: String

    public init(formID: UInt32, formData: String) {
        self.formID = formID
        self.formData = formData
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        formID = try reader.varUInt()
        formData = try reader.string()
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        payload.appendVarUInt(formID)
        try payload.appendString(formData)
        guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}

public struct ModalFormResponse: Equatable, Sendable {
    public static let packetID: UInt16 = 101

    public let formID: UInt32
    public let responseData: String?
    public let cancelReason: UInt8?

    public init(formID: UInt32, responseData: String? = nil, cancelReason: UInt8? = nil) {
        self.formID = formID
        self.responseData = responseData
        self.cancelReason = cancelReason
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        formID = try reader.varUInt()
        responseData = try reader.optional { try $0.string() }
        cancelReason = try reader.optional { try $0.byte() }
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        payload.appendVarUInt(formID)
        try payload.appendOptional(responseData) { try $0.appendString($1) }
        payload.appendOptional(cancelReason) { $0.append($1) }
        guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}
