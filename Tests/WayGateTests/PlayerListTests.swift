import Foundation
import Testing
import WayGate

@Test func playerListPreservesAddAndRemoveEntries() throws {
    let id = try #require(UUID(uuidString: "00112233-4455-6677-8899-aabbccddeeff"))
    let uuid: [UInt8] = [0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11, 0, 0xff, 0xee, 0xdd, 0xcc, 0xbb, 0xaa, 0x99, 0x88]
    let skinBytes: [UInt8] = [4, 0x74, 0x65, 0x73, 0x74] + Array(repeating: 0, count: 37) + [4, 0x54, 0x72, 0x75, 0x65, 0]
    let skin = try PlayerSkinData(bytes: skinBytes)
    let list = PlayerList(entries: [
        .add(.init(id: id, entityUniqueID: -2, username: "p", xuid: "123", buildPlatform: 7, skin: skin, colour: 0xff112233)),
        .remove(id)
    ])
    var payload: [UInt8] = [2, 1, 0]
    payload += uuid
    payload += [3, 1, 0x70, 3, 0x31, 0x32, 0x33, 0, 0, 7, 0, 0, 0]
    payload += skinBytes
    payload += [0, 0, 0, 0x33, 0x22, 0x11, 0xff, 0, 1]
    payload += uuid
    let expected = try BedrockPacket(id: 63, payload: payload)
    #expect(try list.packet() == expected)
    #expect(try PlayerList(decoding: expected) == list)

    var malformed = skinBytes
    malformed[6] = 1
    malformed[10] = 1
    #expect(throws: BedrockError.malformed) { try PlayerSkinData(bytes: malformed) }
}
