import Testing
import WayGate

@Test func updateAbilitiesPreservesLayersAndPermissions() throws {
    let update = UpdateAbilities(data: .init(
        uniqueID: -2, playerPermissions: 1, commandPermissions: 2,
        layers: [.init(kind: .base, abilities: [.build, .flying, .mayFly, .verticalFlySpeed], values: .mayFly)]
    ))
    let payload: [UInt8] = [
        0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x02, 0x01,
        0x01, 0x00, 0x01, 0x06, 0x08, 0x00, 0x00, 0x04, 0x00, 0x00,
        0xcd, 0xcc, 0x4c, 0x3d, 0x00, 0x00, 0x80, 0x3f, 0xcd, 0xcc, 0xcc, 0x3d
    ]
    let expected = try BedrockPacket(id: 187, payload: payload)
    #expect(try update.packet() == expected)
    #expect(try UpdateAbilities(decoding: expected) == update)

    let truncated = try BedrockPacket(id: 187, payload: Array(payload.dropLast()))
    #expect(throws: BedrockError.malformed) { try UpdateAbilities(decoding: truncated) }
}
