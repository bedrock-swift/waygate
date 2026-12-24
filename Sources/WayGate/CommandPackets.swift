import Foundation

public struct CommandOrigin: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case player
        case commandBlock = "commandblock"
        case minecartCommandBlock = "minecartcommandblock"
        case devConsole = "devconsole"
        case test
        case automationPlayer = "automationplayer"
        case clientAutomation = "clientautomation"
        case dedicatedServer = "dedicatedserver"
        case entity
        case virtual
        case gameArgument = "gameargument"
        case entityServer = "entityserver"
        case precompiled
        case gameDirectorEntityServer = "gamedirectorentityserver"
        case scripting
        case executeContext = "executecontext"
    }

    public let kind: Kind
    public let id: UUID
    public let requestID: String
    public let playerUniqueID: Int64

    public init(kind: Kind, id: UUID, requestID: String = "", playerUniqueID: Int64 = 0) {
        self.kind = kind
        self.id = id
        self.requestID = requestID
        self.playerUniqueID = playerUniqueID
    }

    fileprivate init(reading reader: inout BedrockReader) throws {
        guard let kind = Kind(rawValue: try reader.string()) else { throw BedrockError.malformed }
        self.kind = kind
        id = try reader.uuid()
        requestID = try reader.string()
        playerUniqueID = Int64(bitPattern: try reader.littleEndian(UInt64.self))
    }

    fileprivate func append(to bytes: inout [UInt8]) throws {
        try bytes.appendString(kind.rawValue)
        bytes.appendUUID(id)
        try bytes.appendString(requestID)
        bytes.appendLittleEndian(playerUniqueID)
    }
}

public struct CommandRequest: Equatable, Sendable {
    public static let packetID: UInt16 = 77

    public let commandLine: String
    public let origin: CommandOrigin
    public let isInternal: Bool
    public let version: String

    public init(commandLine: String, origin: CommandOrigin, isInternal: Bool = false, version: String) {
        self.commandLine = commandLine
        self.origin = origin
        self.isInternal = isInternal
        self.version = version
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        commandLine = try reader.string()
        origin = try CommandOrigin(reading: &reader)
        isInternal = try reader.bool()
        version = try reader.string()
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        try payload.appendString(commandLine)
        try origin.append(to: &payload)
        payload.append(isInternal ? 1 : 0)
        try payload.appendString(version)
        guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}

public struct CommandOutput: Equatable, Sendable {
    public enum OutputType: String, Sendable {
        case none
        case lastOutput = "lastoutput"
        case silent
        case allOutput = "alloutput"
        case dataSet = "dataset"
    }

    public struct Message: Equatable, Sendable {
        public let text: String
        public let success: Bool
        public var rawText: String? = nil
        public let parameters: [String]

        public init(text: String, success: Bool, parameters: [String] = []) {
            self.text = text
            self.success = success
            self.parameters = parameters
        }

        fileprivate init(reading reader: inout BedrockReader, protocolVersion: Int32) throws {
            text = try reader.string()
            success = try reader.bool()
            let count = try reader.varUInt()
            parameters = try reader.list(count: count, minimumElementSize: 1) { try $0.string() }
            if protocolVersion >= 2235 { rawText = try reader.optional { try $0.string() } }
        }

        fileprivate func append(to bytes: inout [UInt8], protocolVersion: Int32) throws {
            guard let count = UInt32(exactly: parameters.count), parameters.count <= BedrockBatch.maximumBytes else {
                throw BedrockError.limitExceeded
            }
            try bytes.appendString(text)
            bytes.append(success ? 1 : 0)
            bytes.appendVarUInt(count)
            for parameter in parameters {
                try bytes.appendString(parameter)
                guard bytes.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
            }
            if protocolVersion >= 2235 { try bytes.appendOptional(rawText) { try $0.appendString($1) } }
        }
    }

    public static let packetID: UInt16 = 79

    public let origin: CommandOrigin
    public let outputType: OutputType
    public let successCount: UInt32
    public let messages: [Message]
    public let dataSet: String?

    public init(
        origin: CommandOrigin, outputType: OutputType, successCount: UInt32,
        messages: [Message] = [], dataSet: String? = nil
    ) {
        self.origin = origin
        self.outputType = outputType
        self.successCount = successCount
        self.messages = messages
        self.dataSet = dataSet
    }

    public init(decoding packet: BedrockPacket, protocolVersion: Int32 = 2225) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        origin = try CommandOrigin(reading: &reader)
        guard let type = OutputType(rawValue: try reader.string()) else { throw BedrockError.malformed }
        outputType = type
        successCount = try reader.littleEndian(UInt32.self)
        let count = try reader.varUInt()
        messages = try reader.list(count: count, minimumElementSize: 3) { try Message(reading: &$0, protocolVersion: protocolVersion) }
        dataSet = try reader.optional { try $0.string() }
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(protocolVersion: Int32 = 2225, sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        guard messages.count <= BedrockBatch.maximumBytes / 3 else { throw BedrockError.limitExceeded }
        var payload: [UInt8] = []
        try origin.append(to: &payload)
        try payload.appendString(outputType.rawValue)
        payload.appendLittleEndian(successCount)
        payload.appendVarUInt(UInt32(messages.count))
        for message in messages {
            try message.append(to: &payload, protocolVersion: protocolVersion)
            guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        }
        try payload.appendOptional(dataSet) { try $0.appendString($1) }
        guard payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}
