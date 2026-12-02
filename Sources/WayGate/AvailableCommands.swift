public struct AvailableCommands: Equatable, Sendable {
    public enum Permission: String, Sendable {
        case any
        case gameDirectors = "gamedirectors"
        case admin, host, owner
        case `internal`
    }

    public struct Parameter: Equatable, Sendable {
        public let name: String
        public let type: UInt32
        public let optional: Bool
        public let options: UInt8

        public init(name: String, type: UInt32, optional: Bool = false, options: UInt8 = 0) {
            self.name = name
            self.type = type
            self.optional = optional
            self.options = options
        }

        fileprivate init(reading reader: inout BedrockReader) throws {
            name = try reader.string()
            type = try reader.littleEndian(UInt32.self)
            optional = try reader.bool()
            options = try reader.byte()
        }

        fileprivate func append(to bytes: inout [UInt8]) throws {
            try bytes.appendString(name)
            bytes.appendLittleEndian(type)
            bytes.append(optional ? 1 : 0)
            bytes.append(options)
        }
    }

    public struct Overload: Equatable, Sendable {
        public let chaining: Bool
        public let parameters: [Parameter]

        public init(chaining: Bool = false, parameters: [Parameter] = []) {
            self.chaining = chaining
            self.parameters = parameters
        }

        fileprivate init(reading reader: inout BedrockReader) throws {
            chaining = try reader.bool()
            parameters = try reader.commandList(minimumSize: 7, decode: Parameter.init(reading:))
        }

        fileprivate func append(to bytes: inout [UInt8]) throws {
            bytes.append(chaining ? 1 : 0)
            try bytes.appendCommandList(parameters) { try $1.append(to: &$0) }
        }
    }

    public struct Command: Equatable, Sendable {
        public let name: String
        public let description: String
        public let flags: UInt16
        public let permission: Permission
        public let aliasesOffset: UInt32
        public let chainedSubcommandOffsets: [UInt32]
        public let overloads: [Overload]

        public init(
            name: String,
            description: String,
            flags: UInt16 = 0,
            permission: Permission = .any,
            aliasesOffset: UInt32 = .max,
            chainedSubcommandOffsets: [UInt32] = [],
            overloads: [Overload] = [.init()]
        ) {
            self.name = name
            self.description = description
            self.flags = flags
            self.permission = permission
            self.aliasesOffset = aliasesOffset
            self.chainedSubcommandOffsets = chainedSubcommandOffsets
            self.overloads = overloads
        }

        fileprivate init(reading reader: inout BedrockReader) throws {
            name = try reader.string()
            description = try reader.string()
            flags = try reader.littleEndian(UInt16.self)
            guard let permission = Permission(rawValue: try reader.string()) else { throw BedrockError.malformed }
            self.permission = permission
            aliasesOffset = try reader.littleEndian(UInt32.self)
            chainedSubcommandOffsets = try reader.commandList(minimumSize: 4) { try $0.littleEndian(UInt32.self) }
            overloads = try reader.commandList(minimumSize: 2, decode: Overload.init(reading:))
        }

        fileprivate func append(to bytes: inout [UInt8]) throws {
            try bytes.appendString(name)
            try bytes.appendString(description)
            bytes.appendLittleEndian(flags)
            try bytes.appendString(permission.rawValue)
            bytes.appendLittleEndian(aliasesOffset)
            try bytes.appendCommandList(chainedSubcommandOffsets) { $0.appendLittleEndian($1) }
            try bytes.appendCommandList(overloads) { try $1.append(to: &$0) }
        }
    }

    public struct EnumDefinition: Equatable, Sendable {
        public let name: String
        public let valueIndices: [UInt32]

        public init(name: String, valueIndices: [UInt32]) {
            self.name = name
            self.valueIndices = valueIndices
        }

        fileprivate init(reading reader: inout BedrockReader) throws {
            name = try reader.string()
            valueIndices = try reader.commandList(minimumSize: 4) { try $0.littleEndian(UInt32.self) }
        }

        fileprivate func append(to bytes: inout [UInt8]) throws {
            try bytes.appendString(name)
            try bytes.appendCommandList(valueIndices) { $0.appendLittleEndian($1) }
        }
    }

    public struct ChainedValue: Equatable, Sendable {
        public let index: UInt32
        public let value: UInt32

        public init(index: UInt32, value: UInt32) {
            self.index = index
            self.value = value
        }

        fileprivate init(reading reader: inout BedrockReader) throws {
            index = try reader.varUInt()
            value = try reader.varUInt()
        }

        fileprivate func append(to bytes: inout [UInt8]) throws {
            bytes.appendVarUInt(index)
            bytes.appendVarUInt(value)
        }
    }

    public struct ChainedSubcommand: Equatable, Sendable {
        public let name: String
        public let values: [ChainedValue]

        public init(name: String, values: [ChainedValue]) {
            self.name = name
            self.values = values
        }

        fileprivate init(reading reader: inout BedrockReader) throws {
            name = try reader.string()
            values = try reader.commandList(minimumSize: 2, decode: ChainedValue.init(reading:))
        }

        fileprivate func append(to bytes: inout [UInt8]) throws {
            try bytes.appendString(name)
            try bytes.appendCommandList(values) { try $1.append(to: &$0) }
        }
    }

    public struct DynamicEnum: Equatable, Sendable {
        public let name: String
        public let values: [String]

        public init(name: String, values: [String]) {
            self.name = name
            self.values = values
        }

        fileprivate init(reading reader: inout BedrockReader) throws {
            name = try reader.string()
            values = try reader.commandList(minimumSize: 1) { try $0.string() }
        }

        fileprivate func append(to bytes: inout [UInt8]) throws {
            try bytes.appendString(name)
            try bytes.appendCommandList(values) { try $0.appendString($1) }
        }
    }

    public struct EnumConstraint: Equatable, Sendable {
        public let valueIndex: UInt32
        public let enumIndex: UInt32
        public let constraints: [UInt8]

        public init(valueIndex: UInt32, enumIndex: UInt32, constraints: [UInt8]) {
            self.valueIndex = valueIndex
            self.enumIndex = enumIndex
            self.constraints = constraints
        }

        fileprivate init(reading reader: inout BedrockReader) throws {
            valueIndex = try reader.littleEndian(UInt32.self)
            enumIndex = try reader.littleEndian(UInt32.self)
            constraints = Array(try reader.varBytes())
        }

        fileprivate func append(to bytes: inout [UInt8]) throws {
            bytes.appendLittleEndian(valueIndex)
            bytes.appendLittleEndian(enumIndex)
            try bytes.appendVarBytes(constraints)
        }
    }

    public static let packetID: UInt16 = 76

    public let enumValues: [String]
    public let chainedSubcommandValues: [String]
    public let suffixes: [String]
    public let enums: [EnumDefinition]
    public let chainedSubcommands: [ChainedSubcommand]
    public let commands: [Command]
    public let dynamicEnums: [DynamicEnum]
    public let constraints: [EnumConstraint]

    public init(
        enumValues: [String] = [],
        chainedSubcommandValues: [String] = [],
        suffixes: [String] = [],
        enums: [EnumDefinition] = [],
        chainedSubcommands: [ChainedSubcommand] = [],
        commands: [Command] = [],
        dynamicEnums: [DynamicEnum] = [],
        constraints: [EnumConstraint] = []
    ) {
        self.enumValues = enumValues
        self.chainedSubcommandValues = chainedSubcommandValues
        self.suffixes = suffixes
        self.enums = enums
        self.chainedSubcommands = chainedSubcommands
        self.commands = commands
        self.dynamicEnums = dynamicEnums
        self.constraints = constraints
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        enumValues = try reader.commandList(minimumSize: 1) { try $0.string() }
        chainedSubcommandValues = try reader.commandList(minimumSize: 1) { try $0.string() }
        suffixes = try reader.commandList(minimumSize: 1) { try $0.string() }
        enums = try reader.commandList(minimumSize: 2, decode: EnumDefinition.init(reading:))
        chainedSubcommands = try reader.commandList(minimumSize: 2, decode: ChainedSubcommand.init(reading:))
        commands = try reader.commandList(minimumSize: 10, decode: Command.init(reading:))
        dynamicEnums = try reader.commandList(minimumSize: 2, decode: DynamicEnum.init(reading:))
        constraints = try reader.commandList(minimumSize: 9, decode: EnumConstraint.init(reading:))
        guard reader.isEmpty else { throw BedrockError.malformed }
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var bytes: [UInt8] = []
        try bytes.appendCommandList(enumValues) { try $0.appendString($1) }
        try bytes.appendCommandList(chainedSubcommandValues) { try $0.appendString($1) }
        try bytes.appendCommandList(suffixes) { try $0.appendString($1) }
        try bytes.appendCommandList(enums) { try $1.append(to: &$0) }
        try bytes.appendCommandList(chainedSubcommands) { try $1.append(to: &$0) }
        try bytes.appendCommandList(commands) { try $1.append(to: &$0) }
        try bytes.appendCommandList(dynamicEnums) { try $1.append(to: &$0) }
        try bytes.appendCommandList(constraints) { try $1.append(to: &$0) }
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: bytes)
    }
}

public struct UpdateSoftEnum: Equatable, Sendable {
    public enum Action: UInt8, Sendable {
        case add, remove, set
    }

    public static let packetID: UInt16 = 114
    public let enumeration: AvailableCommands.DynamicEnum
    public let action: Action

    public init(enumeration: AvailableCommands.DynamicEnum, action: Action) {
        self.enumeration = enumeration
        self.action = action
    }

    public init(decoding packet: BedrockPacket) throws {
        guard packet.id == Self.packetID else { throw BedrockError.unexpectedPacket(packet.id) }
        guard packet.payload.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        var reader = BedrockReader(packet.payload[...])
        enumeration = try AvailableCommands.DynamicEnum(reading: &reader)
        guard let action = Action(rawValue: try reader.byte()), reader.isEmpty else {
            throw BedrockError.malformed
        }
        self.action = action
    }

    public func packet(sender: UInt8 = 0, target: UInt8 = 0) throws -> BedrockPacket {
        var payload: [UInt8] = []
        try enumeration.append(to: &payload)
        guard payload.count < BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        payload.append(action.rawValue)
        return try BedrockPacket(id: Self.packetID, sender: sender, target: target, payload: payload)
    }
}

private extension BedrockReader {
    mutating func commandList<T>(minimumSize: Int, decode: (inout Self) throws -> T) throws -> [T] {
        let count = try varUInt()
        return try list(count: count, minimumElementSize: minimumSize, decode: decode)
    }
}

private extension Array where Element == UInt8 {
    mutating func appendCommandList<T>(_ values: [T], append encode: (inout Self, T) throws -> Void) throws {
        guard values.count <= BedrockBatch.maximumBytes - count else { throw BedrockError.limitExceeded }
        appendVarUInt(UInt32(values.count))
        for value in values {
            try encode(&self, value)
            guard count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        }
        guard count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
    }
}
