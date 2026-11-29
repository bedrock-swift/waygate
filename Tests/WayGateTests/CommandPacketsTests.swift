import Foundation
import Testing
import WayGate

@Test func commandRequestPreservesThePlayerOrigin() throws {
    let origin = try fixtureOrigin()
    let request = CommandRequest(commandLine: "/time query", origin: origin, version: "1")
    let packet = try BedrockPacket(id: 77, payload: [
        11, 0x2f, 0x74, 0x69, 0x6d, 0x65, 0x20, 0x71, 0x75, 0x65, 0x72, 0x79
    ] + originBytes + [0, 1, 0x31])
    #expect(try request.packet() == packet)
    #expect(try CommandRequest(decoding: packet) == request)
}

@Test func commandOutputPreservesMessagesAndDataSet() throws {
    let output = CommandOutput(
        origin: try fixtureOrigin(), outputType: .dataSet, successCount: 258,
        messages: [.init(text: "ok", success: true, parameters: ["2"])], dataSet: "{}"
    )
    let packet = try BedrockPacket(id: 79, payload: originBytes + [
        7, 0x64, 0x61, 0x74, 0x61, 0x73, 0x65, 0x74, 2, 1, 0, 0,
        1, 2, 0x6f, 0x6b, 1, 1, 1, 0x32, 1, 2, 0x7b, 0x7d
    ])
    #expect(try output.packet() == packet)
    #expect(try CommandOutput(decoding: packet) == output)
    let truncated = try BedrockPacket(id: 79, payload: Array(packet.payload.dropLast()))
    #expect(throws: BedrockError.malformed) { try CommandOutput(decoding: truncated) }
}

private func fixtureOrigin() throws -> CommandOrigin {
    let id = try #require(UUID(uuidString: "00112233-4455-6677-8899-aabbccddeeff"))
    return CommandOrigin(kind: .player, id: id, requestID: "a", playerUniqueID: -2)
}

private let originBytes: [UInt8] = [
    6, 0x70, 0x6c, 0x61, 0x79, 0x65, 0x72,
    0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11, 0, 0xff, 0xee, 0xdd, 0xcc, 0xbb, 0xaa, 0x99, 0x88,
    1, 0x61, 0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff
]
