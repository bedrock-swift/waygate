import Testing
import WayGate

@Test func abilityRequestsEncodeBothValueKinds() throws {
    let flag = RequestAbility(ability: 9, value: .flag(true))
    let flagPacket = try BedrockPacket(id: 184, payload: [18, 1, 1, 0, 0, 0, 0])
    #expect(try flag.packet() == flagPacket)
    #expect(try RequestAbility(decoding: flagPacket) == flag)

    let speed = RequestAbility(ability: 13, value: .speed(0.5))
    let speedPacket = try BedrockPacket(id: 184, payload: [26, 2, 0, 0, 0, 0, 0x3f])
    #expect(try speed.packet() == speedPacket)
    #expect(try RequestAbility(decoding: speedPacket) == speed)

    let invalid = try BedrockPacket(id: 184, payload: [18, 3, 0, 0, 0, 0, 0])
    #expect(throws: BedrockError.malformed) { try RequestAbility(decoding: invalid) }
}

@Test func adventureSettingsAndPlayerGameTypePreserveTheirFields() throws {
    let rules = UpdateAdventureSettings(noPlayerAttacksOnMobs: true, immutableWorld: true)
    let rulesPacket = try BedrockPacket(id: 188, payload: [1, 0, 1, 1, 0])
    #expect(try rules.packet() == rulesPacket)
    #expect(try UpdateAdventureSettings(decoding: rulesPacket) == rules)

    let mode = UpdatePlayerGameType(gameType: 2, uniqueID: -4, tick: 130)
    let modePacket = try BedrockPacket(id: 151, payload: [4, 7, 0x82, 1])
    #expect(try mode.packet() == modePacket)
    #expect(try UpdatePlayerGameType(decoding: modePacket) == mode)
}
