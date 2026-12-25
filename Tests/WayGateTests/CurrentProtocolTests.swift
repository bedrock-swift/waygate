import Testing
import WayGate

@Test func stable2671UsesRecoveryProfile() throws {
    #expect(BedrockProtocol.currentNumber == 2259)
    #expect(BedrockProtocol.currentVersion == "1.26.71")
    let settings = NetworkSettings(compressionThreshold: 256, compression: .snappy)
    let packet = try settings.packet(protocolVersion: 2259)
    #expect(packet.payload == [0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0])
    #expect(try NetworkSettings(decoding: packet, protocolVersion: 2259) == settings)
    let invalid = try BedrockPacket(id: 143, payload: Array(packet.payload.dropLast()) + [3])
    #expect(throws: BedrockError.malformed) { try NetworkSettings(decoding: invalid, protocolVersion: 2259) }
}

@Test func stable2671PreservesTranslationAndTransferOptions() throws {
    var text = TextPacket(kind: .translation, message: "key")
    text.queue = true
    #expect(try TextPacket(decoding: text.packet(protocolVersion: 2259), protocolVersion: 2259) == text)
    var transfer = Transfer(address: "example.org", port: 19142)
    transfer.settings = Transfer.Settings()
    transfer.settings?.title = "Moving"
    transfer.settings?.cancelDelay = 2
    #expect(try Transfer(decoding: transfer.packet(protocolVersion: 2259), protocolVersion: 2259) == transfer)
}

@Test func stable2671PreservesManagedChat() throws {
    var game = StartGame(player: .init(uniqueID: 1, runtimeID: 1), world: .init(name: "world"))
    game.serverJoinInformation = ServerJoinInformation()
    game.managedChat = false
    #expect(try StartGame(decoding: game.packet(protocolVersion: 2259), protocolVersion: 2259) == game)
}
