import Testing
import WayGate

@Test func modalFormRequestWireFormat() throws {
    let form = ModalFormRequest(formID: 300, formData: "{}")
    let packet = try BedrockPacket(id: 100, payload: [0xac, 0x02, 2, 0x7b, 0x7d])
    #expect(try form.packet() == packet)
    #expect(try ModalFormRequest(decoding: packet) == form)
}

@Test func modalFormResponseWireFormat() throws {
    let submitted = ModalFormResponse(formID: 300, responseData: "true")
    let submittedPacket = try BedrockPacket(id: 101, payload: [0xac, 0x02, 1, 4, 116, 114, 117, 101, 0])
    #expect(try submitted.packet() == submittedPacket)
    #expect(try ModalFormResponse(decoding: submittedPacket) == submitted)

    let cancelled = ModalFormResponse(formID: 300, cancelReason: 1)
    let cancelledPacket = try BedrockPacket(id: 101, payload: [0xac, 0x02, 0, 1, 1])
    #expect(try cancelled.packet() == cancelledPacket)
    #expect(try ModalFormResponse(decoding: cancelledPacket) == cancelled)

    let incomplete = try BedrockPacket(id: 101, payload: [0xac, 0x02, 0, 1])
    #expect(throws: BedrockError.malformed) {
        try ModalFormResponse(decoding: incomplete)
    }
}
