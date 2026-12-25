import Crypto
import Foundation
import NetherNet
import RakNet
import Testing
@testable import WayGate

enum LoginMode: Sendable {
    case certificateChain
    case multiplayerToken
}

@Test(.timeLimit(.minutes(1)), arguments: [LoginMode.certificateChain, .multiplayerToken])
func raknetLoginNegotiatesAnEncryptedBedrockSession(_ mode: LoginMode) async throws {
    let signing = P384.Signing.PrivateKey()
    let key = try P384.KeyAgreement.PrivateKey(rawRepresentation: signing.rawRepresentation)
    let clientClaims = Data(#"{"DeviceOS":7}"#.utf8)
    let token = try BedrockJWT.sign(clientClaims, with: signing)
    let login: BedrockLoginServer
    let loginPacket: BedrockPacket
    switch mode {
    case .certificateChain:
        let fixture = try IdentityFixture(client: signing)
        login = BedrockLoginServer(trust: fixture.trust)
        loginPacket = try fixture.packet(clientToken: token)
    case .multiplayerToken:
        let id = try #require(UUID(uuidString: "2ac55962-b2b2-4cfc-83e4-b27250f26cb3"))
        let identity = BedrockIdentity(
            id: id, xuid: "12345", displayName: "FixturePlayer", publicKeyDER: Array(signing.publicKey.derRepresentation)
        )
        login = .multiplayer { presented in
            guard presented == "header.payload.signature" else { throw BedrockError.untrustedIdentity }
            return identity
        }
        #expect(login.protocolVersion == BedrockProtocol.currentNumber)
        let envelope = Data(#"{"AuthenticationType":0,"Token":"header.payload.signature"}"#.utf8)
        loginPacket = try makeLoginPacket(protocolVersion: BedrockProtocol.currentNumber, envelope: envelope, clientToken: token)
    }
    let loopback = RakNetEndpoint.ipv4(IPv4Endpoint(address: 0x7f000001, port: 0))
    let listener = try BedrockListener(on: loopback, login: login)
    defer { listener.close() }

    let client = try await RakNetConnection.dial(listener.localAddress)
    var version: [UInt8] = []
    version.appendBigEndian(login.protocolVersion)
    let settingsRequest = try BedrockPacket(id: 193, payload: version)
    try await client.send(BedrockBatch.encode([settingsRequest]))
    let settings = try #require(try await client.receive())
    let expectedSettings: [UInt8] = login.protocolVersion >= 2259
        ? [0xfe, 13, 0x8f, 1, 0, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0]
        : [0xfe, 12, 0x8f, 1, 0, 2, 1, 0, 0, 0, 0, 0, 0, 0]
    #expect(settings == expectedSettings)

    try await client.send(BedrockBatch.encode([loginPacket], framing: .negotiated))

    let encoded = try #require(try await client.receive())
    let handshake = try #require(try BedrockBatch.decode(encoded, framing: .negotiated).first)
    #expect(handshake.id == 3)
    var payload = BedrockReader(handshake.payload[...])
    let tokenLength = try payload.varUInt()
    let serverToken = String(decoding: try payload.read(Int(tokenLength)), as: UTF8.self)
    let pieces = serverToken.split(separator: ".")
    try #require(pieces.count == 3)
    let header = try JSONDecoder().decode([String: String].self, from: decode(pieces[0]))
    let claims = try JSONDecoder().decode([String: String].self, from: decode(pieces[1]))
    #expect(header["alg"] == "ES384")
    let keyDER = try #require(Data(base64Encoded: header["x5u"] ?? ""))
    let serverKey = try P384.Signing.PublicKey(derRepresentation: keyDER)
    let signature = try P384.Signing.ECDSASignature(rawRepresentation: decode(pieces[2]))
    let input = Data((String(pieces[0]) + "." + String(pieces[1])).utf8)
    #expect(serverKey.isValidSignature(signature, for: input))

    let remote = try P384.KeyAgreement.PublicKey(derRepresentation: keyDER)
    let shared = try key.sharedSecretFromKeyAgreement(with: remote)
    let salt = try decode(try #require(claims["salt"])[...])
    let sessionKey = Array(SHA256.hash(data: salt + shared.withUnsafeBytes { Data($0) }))
    var seal = try BedrockCipher(key: sessionKey)
    var open = try BedrockCipher(key: sessionKey)
    try await client.send(seal.seal([0xfe, 0xff, 1, 4]))

    var sessions = listener.connections.makeAsyncIterator()
    let session = try #require(try await sessions.next())
    #expect(session.clientData == clientClaims)
    #expect(session.identity?.displayName == "FixturePlayer")
    #expect(session.identity?.xuid == "12345")
    let status = try #require(try await client.receive())
    let decryptedStatus = try open.open(status)
    #expect(decryptedStatus == [0xfe, 0xff, 5, 2, 0, 0, 0, 0])

    try await exchangeResourcePack(
        with: session, client: client, seal: &seal, open: &open,
        format: mode == .certificateChain ? .legacy : .v26_60
    )

    let message = try BedrockPacket(id: 9, payload: Array(repeating: 50, count: 20_100))
    try await client.send(seal.seal(BedrockBatch.encode([message], framing: .negotiated)))
    let received = try await session.receive()
    #expect(received == [message])
    try await session.send([message])
    let reply = try #require(try await client.receive())
    let decryptedReply = try open.open(reply)
    #expect(try BedrockBatch.decode(decryptedReply, framing: .negotiated) == [message])
    await session.close()
}

private func exchangeResourcePack(
    with session: BedrockSession, client: RakNetConnection, seal: inout BedrockCipher, open: inout BedrockCipher,
    format: ResourcePackFormat
) async throws {
    func send(_ packets: [BedrockPacket]) async throws {
        try await client.send(seal.seal(BedrockBatch.encode(packets, framing: .negotiated)))
    }
    func receive() async throws -> BedrockPacket {
        let wire = try #require(try await client.receive())
        let packets = try BedrockBatch.decode(open.open(wire), framing: .negotiated)
        try #require(packets.count == 1)
        return try #require(packets.first)
    }

    let id = try #require(UUID(uuidString: "11111111-1111-4111-8111-111111111111"))
    let archive = try ResourcePackArchive(id: id, bytes: Data([1, 2, 3]))
    let packID = archive.dataInfo.packID
    let info = ResourcePacksInfo(texturePacks: [.init(id: id, version: "1.0.0", size: 3)])
    let stack = ResourcePackStack(texturePacks: [.init(id: packID, version: "1.0.0")], baseGameVersion: "1.26.60")
    let exchange = try ResourcePackNegotiation(info: info, stack: stack, archives: [archive], format: format)
    async let trailing = session.negotiateResourcePacks(exchange)

    let cache = try BedrockPacket(id: 129, payload: [1])
    try await send([cache])
    #expect(try await receive() == info.packet(format: format))
    await #expect(throws: BedrockError.concurrentOperation) { try await session.receive() }
    try await send([ResourcePackClientResponse(status: .sendPacks, packIDs: [packID]).packet(format: format)])
    #expect(try await receive() == archive.dataInfo.packet())
    try await send([ResourcePackChunkRequest(packID: packID, index: 0).packet(format: format)])
    let chunk = try await receive()
    #expect(try ResourcePackChunkData(decoding: chunk).data == [1, 2, 3])
    try await send([ResourcePackClientResponse(status: .allPacksDownloaded).packet(format: format)])
    #expect(try await receive() == stack.packet(format: format))

    let game = try BedrockPacket(id: 9, payload: [1])
    try await send([ResourcePackClientResponse(status: .completed).packet(format: format), game])
    let pending = try await trailing
    #expect(pending == [game])
    #expect(await session.clientCacheEnabled == true)
}

@Test func rejectsGuestAndEmptyMultiplayerCredentials() throws {
    for envelope in [
        #"{"AuthenticationType":1,"Token":"header.payload.signature"}"#,
        #"{"AuthenticationType":2,"Token":"header.payload.signature"}"#,
        #"{"AuthenticationType":0,"Token":""}"#
    ] {
        let packet = try makeLoginPacket(protocolVersion: 2225, envelope: Data(envelope.utf8), clientToken: "client")
        let request = try LoginRequest(decoding: packet)
        #expect(throws: BedrockError.untrustedIdentity) { try request.multiplayerToken() }
    }
}

private func decode(_ base64: Substring) throws -> Data {
    var value = base64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    value += String(repeating: "=", count: (4 - value.utf8.count % 4) % 4)
    return try #require(Data(base64Encoded: value))
}

@Test(.timeLimit(.minutes(1))) func loginDeadlineClosesASilentPeer() async throws {
    let loopback = RakNetEndpoint.ipv4(IPv4Endpoint(address: 0x7f000001, port: 0))
    let listener = try RakNetListener.listen(on: loopback)
    defer { listener.close() }
    let client = try await RakNetConnection.dial(listener.localAddress)
    let peer = try #require(try await listener.accept())
    let login = BedrockLoginServer { _ in throw BedrockError.malformed }
    await #expect(throws: BedrockError.timedOut) {
        try await login.accept(on: peer, timeout: .milliseconds(30))
    }
    try await client.close()
}

@Test func clientDataSignedWithAnotherKeyIsRejected() throws {
    let client = P384.Signing.PrivateKey()
    let other = P384.Signing.PrivateKey()
    let token = try BedrockJWT.sign(Data("claims".utf8), with: client)
    #expect(throws: BedrockError.invalidClientToken) {
        try BedrockJWT.verifiedPayload(token, using: other.publicKey)
    }
}

@Test func identityRejectsAnUntrustedOrExpiredChain() throws {
    let client = P384.Signing.PrivateKey()
    let now = Date(timeIntervalSince1970: 200)
    let fixture = try IdentityFixture(client: client, expires: 300)
    let request = try LoginRequest(decoding: fixture.packet(clientToken: "signed-by-client"))
    let identity = try fixture.trust.verify(request, at: now)
    #expect(identity.publicKeyDER == Array(client.publicKey.derRepresentation))

    let anotherRoot = P384.Signing.PrivateKey()
    let other = try LegacyLoginTrust(rootKeyDER: Array(anotherRoot.publicKey.derRepresentation))
    #expect(throws: BedrockError.untrustedIdentity) { try other.verify(request, at: now) }
    #expect(throws: BedrockError.expiredIdentity) {
        try fixture.trust.verify(request, at: Date(timeIntervalSince1970: 300))
    }
}

private struct IdentityFixture {
    let trust: LegacyLoginTrust
    let envelope: Data

    init(client: P384.Signing.PrivateKey, expires: Double = Date.now.timeIntervalSince1970 + 300) throws {
        let root = P384.Signing.PrivateKey()
        let delegation = P384.Signing.PrivateKey()
        trust = try LegacyLoginTrust(rootKeyDER: Array(root.publicKey.derRepresentation))
        func issue(_ signer: P384.Signing.PrivateKey, successor: P384.Signing.PublicKey, claims: [String: Any]) throws -> String {
            var body = claims
            body["identityPublicKey"] = successor.derRepresentation.base64EncodedString()
            body["exp"] = expires
            return try BedrockJWT.sign(JSONSerialization.data(withJSONObject: body), with: signer, includePublicKey: true)
        }
        let chain = try [
            issue(client, successor: root.publicKey, claims: [:]),
            issue(root, successor: delegation.publicKey, claims: ["iss": "Mojang"]),
            issue(delegation, successor: client.publicKey, claims: [
                "iss": "Mojang",
                "extraData": ["displayName": "FixturePlayer", "identity": "2ac55962-b2b2-4cfc-83e4-b27250f26cb3", "XUID": "12345"]
            ])
        ]
        let certificate = try JSONEncoder().encode(["chain": chain])
        envelope = try JSONSerialization.data(withJSONObject: [
            "AuthenticationType": 0, "Certificate": String(decoding: certificate, as: UTF8.self)
        ])
    }

    func packet(clientToken: String) throws -> BedrockPacket {
        let version = BedrockLoginServer(trust: trust).protocolVersion
        return try makeLoginPacket(protocolVersion: version, envelope: envelope, clientToken: clientToken)
    }
}

private func makeLoginPacket(protocolVersion: Int32, envelope: Data, clientToken: String) throws -> BedrockPacket {
    var request: [UInt8] = []
    for field in [Array(envelope), Array(clientToken.utf8)] {
        request.appendLittleEndian(UInt32(field.count))
        request += field
    }
    var payload: [UInt8] = []
    payload.appendBigEndian(protocolVersion)
    payload.appendVarUInt(UInt32(request.count))
    payload += request
    return try BedrockPacket(id: 1, payload: payload)
}

enum JoinCase: Sendable {
    case matching
    case wrongKey
    case wrongRuntimeID
    case peerDisconnect
}

@Test(arguments: [JoinCase.matching, .wrongKey, .wrongRuntimeID, .peerDisconnect])
func nethernetLoginAndSpawnUseTheExpectedIdentity(_ scenario: JoinCase) async throws {
    let signing = P384.Signing.PrivateKey()
    let authenticatedKey = scenario == .wrongKey ? P384.Signing.PrivateKey().publicKey : signing.publicKey
    let clientData = Data(#"{"DeviceOS":7}"#.utf8)
    let clientToken = try BedrockJWT.sign(clientData, with: signing)
    let login = BedrockLoginServer(protocolVersion: 2225) { _ in Array(signing.publicKey.derRepresentation) }
    let envelope = Data(#"{"AuthenticationType":0,"Token":"header.payload.signature"}"#.utf8)
    let request = try makeLoginPacket(protocolVersion: 2225, envelope: envelope, clientToken: clientToken)
    let settings = try BedrockPacket(id: 193, payload: [0, 0, 8, 0xb1])
    let packResponse = try ResourcePackClientResponse(status: .allPacksDownloaded).packet(format: .v26_60)
    let packComplete = try ResourcePackClientResponse(status: .completed).packet(format: .v26_60)
    let radiusRequest = try RequestChunkRadius(radius: 18, maximumRadius: 24).packet()
    let nextPacket = try BedrockPacket(id: 9, payload: [1])
    let ack = if scenario == .peerDisconnect {
        try Disconnect(reason: 44).packet()
    } else {
        try SetLocalPlayerAsInitialized(entityRuntimeID: scenario == .wrongRuntimeID ? 2 : 1).packet()
    }
    let jump = try PlayerAction(runtimeID: 1, action: 8).packet()
    let dimensionDone = try PlayerAction(runtimeID: 1, action: PlayerAction.dimensionChangeDone).packet()
    let respawn = try Respawn(position: .zero, state: .clientReadyToSpawn, runtimeID: 1).packet()
    let transport = LoginTransport([
        try BedrockBatch.encode([settings], transport: .nethernet),
        try BedrockBatch.encode([request], framing: .negotiated, transport: .nethernet),
        try BedrockBatch.encode([packResponse], framing: .negotiated, transport: .nethernet),
        try BedrockBatch.encode([packComplete], framing: .negotiated, transport: .nethernet),
        try BedrockBatch.encode([radiusRequest, nextPacket], framing: .negotiated, transport: .nethernet),
        try BedrockBatch.encode([ack, nextPacket], framing: .negotiated, transport: .nethernet),
        try BedrockBatch.encode([
            jump, NetworkStackLatency(timestamp: 42, needsResponse: true).packet(sender: 1),
            dimensionDone, NetworkStackLatency(timestamp: 43, needsResponse: false).packet(), nextPacket
        ], framing: .negotiated, transport: .nethernet),
        try BedrockBatch.encode([respawn, nextPacket], framing: .negotiated, transport: .nethernet)
    ])
    let key = Array(authenticatedKey.derRepresentation)

    if scenario != .wrongKey {
        let session = try await login.acceptNetherNet(on: transport, authenticatedKey: key)
        #expect(session.clientData == clientData)
        let replies = await transport.replies
        try #require(replies.count == 2)
        #expect(replies[0] == [12, 0x8f, 1, 0, 2, 1, 0, 0, 0, 0, 0, 0, 0])
        #expect(replies[1] == [0xff, 5, 2, 0, 0, 0, 0])

        if scenario == .matching {
            var state: UInt32 = 1
            let payload = (0..<(MessageCodec.maximumSize + 100_000)).map { _ -> UInt8 in
                state ^= state << 13
                state ^= state >> 17
                state ^= state << 5
                return UInt8(truncatingIfNeeded: state)
            }
            let oversized = try BedrockPacket(id: 9, payload: payload)
            await #expect(throws: BedrockError.limitExceeded) { try await session.send([oversized]) }
            #expect(await transport.replies.count == 2)
            #expect(!(await transport.closed))

            let message = try TextPacket(kind: .system, message: "ready").packet()
            await transport.rejectNextSend()
            await #expect(throws: ConnectionError.sendQueueFull) { try await session.send([message]) }
            #expect(await transport.replies.count == 2)
            #expect(!(await transport.closed))
            try await session.send([message])
            let sent = try #require(await transport.replies.last)
            #expect(try BedrockBatch.decode(sent, framing: .negotiated, transport: .nethernet) == [message])
        }

        let game = StartGame(player: .init(uniqueID: 1, runtimeID: 1), world: .init(name: "Test World"))
        let items = ItemRegistry(items: [])
        await #expect(throws: BedrockError.invalidSessionState) { try await session.startGame(game, items: items) }
        let packs = try ResourcePackNegotiation(
            info: ResourcePacksInfo(), stack: ResourcePackStack(baseGameVersion: game.gameVersion), format: .v26_60
        )
        #expect(try await session.negotiateResourcePacks(packs).isEmpty)
        let dimensions = DimensionData(definitions: [])
        try await session.startGame(game, items: items, dimensions: dimensions)
        let start = try #require(await transport.replies.last)
        let packets = try BedrockBatch.decode(start, framing: .negotiated, transport: .nethernet)
        #expect(packets == (try [
            dimensions.packet(), JigsawStructureData.empty().packet(), VoxelShapes().packet(), game.packet(), items.packet()
        ]))
        await #expect(throws: BedrockError.invalidSessionState) { try await session.startGame(game, items: items) }

        let chunk = LevelChunk(x: 0, z: 0, dimension: 0, subChunkCount: 0, payload: [1, 2, 0])
        await #expect(throws: BedrockError.invalidSessionState) {
            try await session.spawn(at: game.world.spawn, with: [chunk])
        }
        let deferred = try BedrockPacket(id: 9, payload: [0])
        let radiusPackets = AsyncStream<BedrockPacket>.makeStream()
        let radius = try await session.negotiateChunkRadius(maximum: 8, pendingPackets: [deferred]) {
            radiusPackets.continuation.yield($0)
        }
        radiusPackets.continuation.finish()
        var radiusTrace: [BedrockPacket] = []
        for await packet in radiusPackets.stream { radiusTrace.append(packet) }
        #expect(radiusTrace == [deferred, radiusRequest, nextPacket])
        #expect(radius.radius == 8)
        #expect(radius.pendingPackets == [deferred, nextPacket])
        let radiusReply = try #require(await transport.replies.last)
        let expected = try ChunkRadiusUpdated(radius: 8).packet()
        #expect(try BedrockBatch.decode(radiusReply, framing: .negotiated, transport: .nethernet) == [expected])

        let wrongDimension = LevelChunk(x: 0, z: 0, dimension: 1, subChunkCount: 0, payload: chunk.payload)
        await #expect(throws: BedrockError.malformed) {
            try await session.spawn(at: game.world.spawn, with: [wrongDimension])
        }
        await #expect(throws: BedrockError.invalidSessionState) { try await session.waitForSpawn() }
        let beforeSpawn = await transport.replies.count
        try await session.spawn(at: game.world.spawn, with: [chunk])
        let spawn = try await transport.replies.dropFirst(beforeSpawn).map {
            try BedrockBatch.decode($0, framing: .negotiated, transport: .nethernet)
        }
        let publisher = NetworkChunkPublisherUpdate(position: game.world.spawn, radiusInBlocks: 128)
        #expect(spawn == (try [[publisher.packet()], [chunk.packet()], [PlayStatus.playerSpawn.packet(), CreativeContent().packet()]]))
        await #expect(throws: BedrockError.invalidSessionState) {
            try await session.spawn(at: game.world.spawn, with: [chunk])
        }
        if scenario == .peerDisconnect {
            await #expect(throws: BedrockError.peerDisconnected(reason: 44)) {
                try await session.waitForSpawn(pendingPackets: radius.pendingPackets)
            }
            #expect(await transport.closed)
        } else if scenario == .wrongRuntimeID {
            await #expect(throws: BedrockError.malformed) {
                try await session.waitForSpawn(pendingPackets: radius.pendingPackets)
            }
            #expect(await transport.closed)
        } else {
            let observed = AsyncStream<BedrockPacket>.makeStream()
            let resumed = try await session.waitForSpawn(pendingPackets: radius.pendingPackets) {
                observed.continuation.yield($0)
            }
            observed.continuation.finish()
            var packets: [BedrockPacket] = []
            for await packet in observed.stream { packets.append(packet) }
            #expect(packets == [deferred, nextPacket, ack, nextPacket])
            #expect(resumed == [deferred, nextPacket, nextPacket])
            let afterDimensionChange = try await session.waitForDimensionChange(pendingPackets: resumed)
            let latencyReply = try #require(await transport.replies.last)
            let reply = try NetworkStackLatency(timestamp: 42, needsResponse: false).packet(target: 1)
            #expect(try BedrockBatch.decode(latencyReply, framing: .negotiated, transport: .nethernet) == [reply])
            let pendingReply = try NetworkStackLatency(timestamp: 43, needsResponse: false).packet()
            #expect(afterDimensionChange == [deferred, nextPacket, nextPacket, jump, pendingReply, nextPacket])
            let afterRespawn = try await session.waitForRespawnRequest(pendingPackets: afterDimensionChange)
            #expect(afterRespawn == afterDimensionChange + [nextPacket])
        }
        await session.close()
    } else {
        await #expect(throws: BedrockError.untrustedIdentity) {
            try await login.acceptNetherNet(on: transport, authenticatedKey: key)
        }
        #expect(await transport.replies.count == 1)
        #expect(await transport.closed)
    }
}

private actor LoginTransport: BedrockTransport {
    private var requests: ArraySlice<[UInt8]>
    private var rejectSend = false
    private(set) var replies: [[UInt8]] = []
    private(set) var closed = false

    init(_ requests: [[UInt8]]) {
        self.requests = requests[...]
    }

    func receive() async throws -> [UInt8]? { requests.popFirst() }
    func rejectNextSend() { rejectSend = true }
    func send(_ payload: [UInt8]) async throws {
        if rejectSend {
            rejectSend = false
            throw ConnectionError.sendQueueFull
        }
        replies.append(payload)
    }
    func close() async { closed = true }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NETHERNET_TEST_LIBRARY"] != nil))
func nativeNetherNetConnectionCarriesLoginAndSpawn() async throws {
    let library = try LibDataChannel(libraryPath: #require(ProcessInfo.processInfo.environment["NETHERNET_TEST_LIBRARY"]))
    let signing = P384.Signing.PrivateKey()
    let key = Array(signing.publicKey.derRepresentation)
    let signaling = TestPeerSignaling()
    let client = NetherNetConnection(networkID: 1, connectionID: 3, signaling: signaling, peer: try library.makePeer())
    let serverPeer = RejectFirstSendPeer(try library.makePeer())
    let server = NetherNetConnection(
        networkID: 2, connectionID: 3, signaling: signaling, peer: serverPeer, authenticatedRemoteKey: key
    )
    await signaling.bind(client: client, server: server)
    let timeout = Task {
        try await Task.sleep(for: .seconds(20))
        await client.close()
        await server.close()
    }
    defer { timeout.cancel() }

    do {
        try await runNativeSpawn(client: client, server: server, signing: signing, key: key)
    } catch {
        await client.close()
        await server.close()
        throw error
    }
    await client.close()
    await server.close()
}

private func runNativeSpawn(
    client: NetherNetConnection, server: NetherNetConnection, signing: P384.Signing.PrivateKey, key: [UInt8]
) async throws {
    try await client.start()
    let deadline = ContinuousClock.now.advanced(by: .seconds(8))
    while true {
        let open = await (client.isOpen, server.isOpen)
        if open.0 && open.1 { break }
        guard .now < deadline else { throw BedrockError.timedOut }
        try await Task.sleep(for: .milliseconds(10))
    }

    let protocolVersion: Int32 = 2225
    let login = BedrockLoginServer(protocolVersion: protocolVersion) { _ in key }
    let stream = AsyncStream<NetherNetConnection>.makeStream()
    stream.continuation.yield(server)
    defer { stream.continuation.finish() }
    async let serving: Void = login.handleConnections(on: stream.stream, onError: { Issue.record($0) }) { session in
        try await serveNativeSpawn(on: session)
    }
    var incoming = client.messages.makeAsyncIterator()

    func send(_ packet: BedrockPacket, framing: BedrockBatch.Framing = .negotiated) async throws {
        try await client.send(BedrockBatch.encode([packet], framing: framing, transport: .nethernet))
    }

    func receive(framing: BedrockBatch.Framing = .negotiated) async throws -> [BedrockPacket] {
        let bytes = try #require(try await incoming.next())
        return try BedrockBatch.decode(bytes, framing: framing, transport: .nethernet)
    }

    let settings = try BedrockPacket(id: 193, payload: [0, 0, 8, 0xb1])
    try await send(settings, framing: .initial)
    #expect(try await receive(framing: .initial).map(\.id) == [NetworkSettings.packetID])

    let token = try BedrockJWT.sign(Data("{}".utf8), with: signing)
    let envelope = Data(#"{"AuthenticationType":0,"Token":"header.payload.signature"}"#.utf8)
    try await send(makeLoginPacket(protocolVersion: protocolVersion, envelope: envelope, clientToken: token))
    #expect(try await receive() == [PlayStatus.loginSuccess.packet()])
    #expect(try await receive().map(\.id) == [ResourcePacksInfo.packetID])
    try await send(ClientCacheStatus(enabled: true).packet())
    try await send(ResourcePackClientResponse(status: .allPacksDownloaded).packet(format: .v26_60))
    #expect(try await receive().map(\.id) == [ResourcePackStack.packetID])
    try await send(ResourcePackClientResponse(status: .completed).packet(format: .v26_60))
    let worldPackets = try await receive()
    #expect(worldPackets.map(\.id) == [
        JigsawStructureData.packetID, VoxelShapes.packetID, StartGame.packetID, ItemRegistry.packetID,
        BiomeDefinitionList.packetID
    ])
    let items = try ItemRegistry(decoding: #require(worldPackets.first { $0.id == ItemRegistry.packetID }))
    #expect(items == nativeSpawnItems)
    #expect(worldPackets.last == (try nativeSpawnBiomes.packet()))

    try await send(RequestChunkRadius(radius: 2, maximumRadius: 2).packet())
    #expect(try await receive().map(\.id) == [ChunkRadiusUpdated.packetID])
    let introduction = try await receive()
    #expect(introduction.map(\.id) == [NetworkChunkPublisherUpdate.packetID, AvailableActorIdentifiers.packetID])
    let registry = try AvailableActorIdentifiers(decoding: #require(introduction.last))
    #expect(registry == (try AvailableActorIdentifiers(names: ["minecraft:player"])))
    let chunks = try await receive()
    let chunk = try LevelChunk(decoding: #require(chunks.first))
    #expect(chunk.subChunkLimit == -1)
    #expect(chunk.cacheEnabled)
    #expect(chunk.blobHashes == [nativeBiomeBlob.hash])
    #expect(chunk.payload == [0])
    #expect(try await receive() == [PlayStatus.playerSpawn.packet(), CreativeContent().packet()])
    try await send(ClientCacheBlobStatus(missing: [nativeBiomeBlob.hash], found: []).packet())
    let blobs = try await receive()
    let cache = try ClientCacheMissResponse(decoding: #require(blobs.first))
    #expect(cache.blobs == [nativeBiomeBlob])
    let chunkData = try LevelChunkPayload(decoding: nativeBiomeBlob.data + chunk.payload, subChunkCount: 0, biomeCount: 24)
    #expect(chunkData.subChunks.isEmpty)
    #expect(chunkData.biomes == Array(repeating: PalettedStorage(uniform: 1), count: 24))
    try await send(ClientCacheBlobStatus(missing: [], found: [nativeBiomeBlob.hash]).packet())
    let request = SubChunkRequest(dimension: 0, center: .zero, offsets: [.zero, SIMD3(0, 1, 0)])
    try await send(request.packet())
    try await send(Interact(action: .openInventory, targetRuntimeID: 0).packet())
    let latency = NetworkStackLatency(timestamp: 123, needsResponse: true)
    try await send(latency.packet())
    let nextRequest = SubChunkRequest(dimension: 0, center: SIMD3(1, 0, 0), offsets: [SIMD3(0, 1, 0)])
    try await send(nextRequest.packet())
    let responses = try await receive()
    let subChunks = try SubChunkResponse(decoding: #require(responses.first))
    #expect(subChunks.center == .zero)
    #expect(subChunks.entries.map(\.status) == [.success, .allAir])
    let floor = try #require(subChunks.entries.first)
    let floorSection = try SubChunk(decoding: #require(floor.data))
    #expect(floorSection.layers == [PalettedStorage(uniform: 3)])
    #expect(floor.heightMap == .heights(Array(repeating: 15, count: 256)))
    #expect(floor.renderHeightMap == floor.heightMap)
    #expect(subChunks.entries.last?.heightMap == .tooLow)
    #expect(try await receive() == [NetworkStackLatency(timestamp: 123, needsResponse: false).packet()])
    let nextResponses = try await receive()
    let nextSubChunks = try SubChunkResponse(decoding: #require(nextResponses.first))
    #expect(nextSubChunks.center == nextRequest.center)
    #expect(nextSubChunks.entries.map(\.offset) == nextRequest.offsets)
    #expect(nextSubChunks.entries.map(\.status) == [.allAir])
    try await client.send(BedrockBatch.encode([
        SetLocalPlayerAsInitialized(entityRuntimeID: 1).packet(),
        nextRequest.packet()
    ], framing: .negotiated, transport: .nethernet))
    let snapshot = try await receive()
    let inventory = try InventoryContent(decoding: #require(snapshot.first))
    #expect(inventory.windowID == 0)
    #expect(inventory.slots == Array(repeating: .empty, count: 36))
    let update = try await receive()
    let slot = try InventorySlot(decoding: #require(update.first))
    #expect(slot.windowID == 0)
    #expect(slot.slot == 3)
    #expect(slot.item.stack == ItemStack(networkID: 1, count: 2))
    #expect(slot.item.stackNetworkID == 1)
    try await send(RequestChunkRadius(radius: 12, maximumRadius: 16).packet())
    #expect(try await receive() == [ChunkRadiusUpdated(radius: 8).packet()])
    let movement = PlayerAuthInput(
        rotation: .zero, position: SIMD3(0, 64, 1), move: SIMD2(0, 1), headYaw: 0, flags: [10],
        inputMode: 1, playMode: 0, interactionModel: 1, interactionRotation: .zero, tick: 20, delta: SIMD3(0, 0, 1),
        analogueMove: .zero, cameraOrientation: SIMD3(0, 0, 1), rawMove: SIMD2(0, 1)
    )
    try await send(movement.packet())
    let changes = try await receive()
    let block = try UpdateBlock(decoding: #require(changes.first))
    #expect(block == UpdateBlock(position: SIMD3(0, 63, 1), runtimeID: 42))
    let attributes = try UpdateAttributes(decoding: #require(changes.last))
    #expect(attributes.runtimeID == 1)
    #expect(attributes.tick == 20)
    #expect(attributes.attributes.first?.value == 16)
    let opening = try await receive()
    let container = try ContainerOpen(decoding: #require(opening.first))
    #expect(opening.first?.payload == [1, 0, 0, 126, 2, 1])
    #expect(container.position == SIMD3(0, 63, 1))
    let source = ItemStackRequest.Slot(container: .init(id: 27), slot: 3, stackNetworkID: 1)
    let stackRequest = ItemStackRequest(entries: [.init(requestID: -3, actions: [.drop(count: 1, source: source, randomly: false)])])
    try await send(stackRequest.packet())
    let stackResponses = try await receive()
    let stackResponse = try ItemStackResponse(decoding: #require(stackResponses.first))
    #expect(stackResponse.entries == [.init(status: 1, requestID: -3)])
    try await send(ContainerClose(windowID: container.windowID, containerType: container.containerType, serverSide: false).packet())
    let closing = try await receive()
    let reason = try Disconnect(decoding: #require(closing.first))
    #expect(reason.screen?.message == "Session ended")
    await client.close()
    stream.continuation.finish()
    await serving
}

private func serveNativeSpawn(on session: BedrockSession) async throws {
    let game = StartGame(player: .init(uniqueID: 1, runtimeID: 1), world: .init(name: "Test World"))
    let stack = ResourcePackStack(baseGameVersion: game.gameVersion)
    let packs = try ResourcePackNegotiation(info: .init(), stack: stack, format: .v26_60)
    let pending = try await session.negotiateResourcePacks(packs)
    try await session.startGame(game, items: nativeSpawnItems, biomes: nativeSpawnBiomes)
    let negotiated = try await session.negotiateChunkRadius(maximum: 2, pendingPackets: pending)
    #expect(await session.clientCacheEnabled == true)
    let chunk = LevelChunk(
        x: 0, z: 0, dimension: 0, subChunkCount: 0, subChunkLimit: -1,
        cacheEnabled: true, blobHashes: [nativeBiomeBlob.hash], payload: [0]
    )
    let registry = try AvailableActorIdentifiers(names: ["minecraft:player"])
    try await session.spawn(at: game.world.spawn, with: [chunk], actorIdentifiers: registry)
    let terrain = try SubChunk(y: 0, layers: [PalettedStorage(uniform: 3)]).encode()
    let pendingPackets = try await session.waitForSpawn(
        pendingPackets: negotiated.pendingPackets,
        respondToSubChunkRequest: { request in
            SubChunkResponse(cacheEnabled: true, dimension: request.dimension, center: request.center, entries: request.offsets.map {
                if $0.y == 0 {
                    let heightMap = SubChunkResponse.HeightMap.heights(Array(repeating: 15, count: 256))
                    return .init(offset: $0, status: .success, data: terrain, heightMap: heightMap, renderHeightMap: heightMap)
                }
                return .init(offset: $0, status: .allAir, heightMap: .tooLow, renderHeightMap: .tooLow)
            })
        },
        respondToCacheBlobStatus: { status in
            status.missing.contains(nativeBiomeBlob.hash) ? ClientCacheMissResponse(blobs: [nativeBiomeBlob]) : nil
        },
        onPacket: nil
    )
    #expect(pendingPackets == (try [
        Interact(action: .openInventory, targetRuntimeID: 0).packet(),
        SubChunkRequest(dimension: 0, center: SIMD3(1, 0, 0), offsets: [SIMD3(0, 1, 0)]).packet()
    ]))
    let inventory = InventoryContent(
        windowID: 0, slots: Array(repeating: .empty, count: 36), container: FullContainerName(id: 0)
    )
    try await session.send([inventory.packet()])
    let item = ItemInstance(stack: ItemStack(networkID: 1, count: 2), stackNetworkID: 1)
    try await session.send([InventorySlot(windowID: 0, slot: 3, item: item).packet()])
    let radiusPackets = try #require(try await session.receive())
    let radius = try RequestChunkRadius(decoding: #require(radiusPackets.first))
    #expect(try await session.updateChunkRadius(radius, maximum: 8) == 8)
    let received = try #require(try await session.receive())
    let first = try #require(received.first)
    let movement = try PlayerAuthInput(decoding: first)
    #expect(movement.tick == 20)
    #expect(movement.position == SIMD3(0, 64, 1))
    #expect(movement.flags == [10])
    let block = UpdateBlock(position: SIMD3(0, 63, 1), runtimeID: 42)
    let health = UpdateAttributes.Attribute(
        name: "minecraft:health", minimum: 0, maximum: 20, value: 16, defaultMinimum: 0,
        defaultMaximum: 20, defaultValue: 20
    )
    let attributes = UpdateAttributes(runtimeID: 1, attributes: [health], tick: movement.tick)
    try await session.send([block.packet(), attributes.packet()])
    let container = ContainerOpen(windowID: 1, containerType: 0, position: SIMD3(0, 63, 1))
    try await session.send([container.packet()])
    let requestPackets = try #require(try await session.receive())
    let stackRequest = try ItemStackRequest(decoding: #require(requestPackets.first))
    let entry = try #require(stackRequest.entries.first)
    #expect(entry.requestID == -3)
    #expect(entry.actions == [.drop(
        count: 1, source: .init(container: .init(id: 27), slot: 3, stackNetworkID: 1), randomly: false
    )])
    try await session.send([ItemStackResponse(entries: [.init(status: 1, requestID: entry.requestID)]).packet()])
    let closePackets = try #require(try await session.receive())
    let containerClose = try ContainerClose(decoding: #require(closePackets.first))
    #expect(containerClose == ContainerClose(windowID: 1, containerType: 0, serverSide: false))
    try await session.disconnect(Disconnect(reason: 0, screen: .init(message: "Session ended")))
    #expect(try await session.receive() == nil)
}

private let nativeBiomeBlob = ClientCacheMissResponse.Blob(hash: 42, data: [1, 2] + Array(repeating: 255, count: 23))

private let nativeSpawnItems = ItemRegistry(items: (1...2_080).map { index in
    .init(name: "test:item_\(index)", runtimeID: Int16(index), componentBased: false, version: 0)
})

private let nativeSpawnBiomes = BiomeDefinitionList(definitions: [
    .init(
        name: "plains", temperature: 0.8, downfall: 0.4, depth: 0.125, scale: 0.05,
        mapWaterColor: 0xa544aff5, rain: true
    )
])

private actor TestPeerSignaling: NetherNetSignaling {
    private weak var client: NetherNetConnection?
    private weak var server: NetherNetConnection?

    func bind(client: NetherNetConnection, server: NetherNetConnection) {
        self.client = client
        self.server = server
    }

    func send(_ signal: Signal, to networkID: UInt64) async throws {
        guard let receiver = networkID == 1 ? server : client else { throw ConnectionError.closed }
        try await receiver.receive(signal)
    }
}

private final class RejectFirstSendPeer: WebRTCPeer, @unchecked Sendable {
    private let peer: any WebRTCPeer
    private let lock = NSLock()
    private var rejected = false

    init(_ peer: any WebRTCPeer) { self.peer = peer }

    var events: AsyncStream<PeerEvent> { peer.events }

    func offer() throws { try peer.offer() }
    func remoteDescription(_ sdp: String, kind: Signal.Kind) throws { try peer.remoteDescription(sdp, kind: kind) }
    func remoteCandidate(_ candidate: String) throws { try peer.remoteCandidate(candidate) }
    func close() { peer.close() }

    func send(_ segments: [[UInt8]], on channel: DataChannel) throws {
        try lock.withLock {
            if !rejected {
                rejected = true
                throw ConnectionError.sendQueueFull
            }
            try peer.send(segments, on: channel)
        }
    }
}
