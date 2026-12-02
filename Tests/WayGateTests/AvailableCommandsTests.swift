import Testing
import WayGate

@Test func availableCommandsPreserveTheirWireTables() throws {
    let commands = AvailableCommands(
        enumValues: ["help"], chainedSubcommandValues: ["as"], suffixes: ["s"],
        enums: [.init(name: "helpAliases", valueIndices: [0])],
        chainedSubcommands: [.init(name: "chain", values: [.init(index: 0, value: 8)])],
        commands: [.init(
            name: "help", description: "Show help", flags: 4, aliasesOffset: 0, chainedSubcommandOffsets: [0],
            overloads: [.init(chaining: true, parameters: [.init(name: "arg", type: 0x100001, optional: true, options: 1)])]
        )],
        dynamicEnums: [.init(name: "players", values: ["alice"])],
        constraints: [.init(valueIndex: 0, enumIndex: 0, constraints: [1])]
    )
    let payload: [UInt8] = [
        0x01, 0x04, 0x68, 0x65, 0x6c, 0x70, 0x01, 0x02, 0x61, 0x73, 0x01, 0x01,
        0x73, 0x01, 0x0b, 0x68, 0x65, 0x6c, 0x70, 0x41, 0x6c, 0x69, 0x61, 0x73,
        0x65, 0x73, 0x01, 0x00, 0x00, 0x00, 0x00, 0x01, 0x05, 0x63, 0x68, 0x61,
        0x69, 0x6e, 0x01, 0x00, 0x08, 0x01, 0x04, 0x68, 0x65, 0x6c, 0x70, 0x09,
        0x53, 0x68, 0x6f, 0x77, 0x20, 0x68, 0x65, 0x6c, 0x70, 0x04, 0x00, 0x03,
        0x61, 0x6e, 0x79, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00,
        0x01, 0x01, 0x01, 0x03, 0x61, 0x72, 0x67, 0x01, 0x00, 0x10, 0x00, 0x01,
        0x01, 0x01, 0x07, 0x70, 0x6c, 0x61, 0x79, 0x65, 0x72, 0x73, 0x01, 0x05,
        0x61, 0x6c, 0x69, 0x63, 0x65, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x01, 0x01
    ]
    let expected = try BedrockPacket(id: 76, payload: payload)
    #expect(try commands.packet() == expected)
    #expect(try AvailableCommands(decoding: expected) == commands)
    let truncated = try BedrockPacket(id: 76, payload: Array(payload.dropLast()))
    #expect(throws: BedrockError.malformed) { try AvailableCommands(decoding: truncated) }
}

@Test func softEnumUpdatesPreserveTheOperationAndOptions() throws {
    let enumeration = AvailableCommands.DynamicEnum(name: "players", values: ["alex", "steve"])
    let options: [UInt8] = [
        0x07, 0x70, 0x6c, 0x61, 0x79, 0x65, 0x72, 0x73, 0x02,
        0x04, 0x61, 0x6c, 0x65, 0x78, 0x05, 0x73, 0x74, 0x65, 0x76, 0x65
    ]
    for (action, wire): (UpdateSoftEnum.Action, UInt8) in [(.add, 0), (.remove, 1), (.set, 2)] {
        let update = UpdateSoftEnum(enumeration: enumeration, action: action)
        let expected = try BedrockPacket(id: 114, payload: options + [wire])
        #expect(try update.packet() == expected)
        #expect(try UpdateSoftEnum(decoding: expected) == update)
    }
    let invalid = try BedrockPacket(id: 114, payload: options + [3])
    #expect(throws: BedrockError.malformed) { try UpdateSoftEnum(decoding: invalid) }
}
