import Foundation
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

@Test func networkSettingsPreserveRecoveryProfiles() throws {
    for profile: UInt8 in [1, 2] {
        let settings = NetworkSettings(compressionThreshold: 256, compression: .snappy, recoveryProfile: profile)
        let packet = try settings.packet(protocolVersion: 2259)
        #expect(packet.payload.last == profile)
        #expect(try NetworkSettings(decoding: packet, protocolVersion: 2259) == settings)
    }
    let invalid = NetworkSettings(compressionThreshold: 256, compression: .snappy, recoveryProfile: 3)
    #expect(throws: BedrockError.malformed) { try invalid.packet(protocolVersion: 2259) }
    let legacy = NetworkSettings(compressionThreshold: 256, compression: .zlib)
    #expect(try legacy.packet(protocolVersion: 2225).payload.count == 10)
    #expect(try NetworkSettings(decoding: legacy.packet(protocolVersion: 2225), protocolVersion: 2225) == legacy)
}

@Test func commandOutputPreservesRawTextPerMessage() throws {
    var message = CommandOutput.Message(text: "key", success: true, parameters: ["value"])
    message.rawText = "raw"
    let output = CommandOutput(
        origin: CommandOrigin(kind: .player, id: UUID(), requestID: "request"),
        outputType: .allOutput, successCount: 2,
        messages: [.init(text: "plain", success: true), message]
    )
    let packet = try output.packet(protocolVersion: 2259)
    #expect(Array(packet.payload.suffix(6)) == [1, 3, 114, 97, 119, 0])
    #expect(try CommandOutput(decoding: packet, protocolVersion: 2259) == output)
    let truncated = try BedrockPacket(id: CommandOutput.packetID, payload: Array(packet.payload.dropLast(2)))
    #expect(throws: BedrockError.malformed) { try CommandOutput(decoding: truncated, protocolVersion: 2259) }
}
