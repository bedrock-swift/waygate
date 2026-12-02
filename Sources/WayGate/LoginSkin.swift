import Foundation

extension PlayerSkinData {
    public init(clientData: Data, trusted: Bool = false) throws {
        guard clientData.count <= BedrockBatch.maximumBytes else { throw BedrockError.limitExceeded }
        let skin = try JSONDecoder().decode(LoginSkin.self, from: clientData)
        try self.init(bytes: skin.encode(trusted: trusted))
    }
}

private struct LoginSkin: Decodable {
    let skinID: String
    let skinData: String
    let skinImageWidth: UInt32
    let skinImageHeight: UInt32
    let skinResourcePatch: String
    let animations: [Animation]?
    let capeData: String?
    let capeImageWidth: UInt32?
    let capeImageHeight: UInt32?
    let geometry: String?
    let geometryVersion: String?
    let skinAnimationData: String?
    let capeID: String?
    let armSize: String?
    let skinColor: String?
    let personaPieces: [Piece]?
    let tints: [Tint]?
    let premiumSkin: Bool?
    let personaSkin: Bool?
    let capeOnClassicSkin: Bool?
    let profileHash: String?

    enum CodingKeys: String, CodingKey {
        case skinID = "SkinId"
        case skinData = "SkinData"
        case skinImageWidth = "SkinImageWidth"
        case skinImageHeight = "SkinImageHeight"
        case skinResourcePatch = "SkinResourcePatch"
        case animations = "AnimatedImageData"
        case capeData = "CapeData"
        case capeImageWidth = "CapeImageWidth"
        case capeImageHeight = "CapeImageHeight"
        case geometry = "SkinGeometryData"
        case geometryVersion = "SkinGeometryDataEngineVersion"
        case skinAnimationData = "SkinAnimationData"
        case capeID = "CapeId"
        case armSize = "ArmSize"
        case skinColor = "SkinColor"
        case personaPieces = "PersonaPieces"
        case tints = "PieceTintColors"
        case premiumSkin = "PremiumSkin"
        case personaSkin = "PersonaSkin"
        case capeOnClassicSkin = "CapeOnClassicSkin"
        case profileHash = "ProfileHash"
    }

    func encode(trusted: Bool) throws -> [UInt8] {
        var bytes: [UInt8] = []
        try bytes.appendString(skinID)
        try bytes.appendVarBytes(decodeBase64(skinResourcePatch))
        try appendImage(skinData, width: skinImageWidth, height: skinImageHeight, to: &bytes)
        let animations = animations ?? []
        bytes.appendVarUInt(UInt32(animations.count))
        for animation in animations {
            try appendImage(animation.image, width: animation.imageWidth, height: animation.imageHeight, to: &bytes)
            guard animation.frames.isFinite else { throw BedrockError.malformed }
            bytes.appendVarUInt(animation.type)
            bytes.appendLittleEndian(animation.frames.bitPattern)
            bytes.appendVarUInt(animation.animationExpression ?? 0)
        }
        try appendImage(capeData, width: capeImageWidth ?? 0, height: capeImageHeight ?? 0, to: &bytes)
        try bytes.appendVarBytes(decodeBase64(geometry))
        try bytes.appendVarBytes(decodeBase64(geometryVersion))
        try bytes.appendVarBytes(decodeBase64(skinAnimationData))
        try bytes.appendString(capeID ?? "")
        try bytes.appendString(skinID + (capeID ?? ""))
        bytes.append(armSize == "slim" ? 0 : 1)
        try appendColor(skinColor ?? "#0", alpha: skinColor == nil || skinColor == "" ? 0 : 255, to: &bytes)

        let pieces = personaPieces ?? []
        bytes.appendVarUInt(UInt32(pieces.count))
        for piece in pieces {
            try piece.append(to: &bytes)
        }
        let tints = tints ?? []
        bytes.appendVarUInt(UInt32(tints.count))
        for tint in tints {
            try tint.append(to: &bytes)
        }

        for flag in [premiumSkin ?? false, personaSkin ?? false, capeOnClassicSkin ?? false, true, true] {
            bytes.append(flag ? 1 : 0)
        }
        try bytes.appendString(trusted ? "True" : "False")
        try bytes.appendString(profileHash ?? "")
        return bytes
    }
}

private struct Animation: Decodable {
    let image: String
    let imageWidth: UInt32
    let imageHeight: UInt32
    let type: UInt32
    let frames: Float
    let animationExpression: UInt32?

    enum CodingKeys: String, CodingKey {
        case image = "Image"
        case imageWidth = "ImageWidth"
        case imageHeight = "ImageHeight"
        case type = "Type"
        case frames = "Frames"
        case animationExpression = "AnimationExpression"
    }
}

private struct Piece: Decodable {
    let id: String
    let type: String
    let packID: String
    let isDefault: Bool
    let productID: String

    enum CodingKeys: String, CodingKey {
        case id = "PieceId"
        case type = "PieceType"
        case packID = "PackId"
        case isDefault = "IsDefault"
        case productID = "ProductId"
    }

    private static let types = [
        "", "skeleton", "body", "skin", "bottom", "feet", "dress", "top", "high_pants", "hands", "outerwear",
        "facial_hair", "mouth", "eyes", "hair", "hood", "back", "face_accessory", "head", "legs", "left_leg",
        "right_leg", "arms", "left_arm", "right_arm", "capes", "classic_skin", "emote", "unsupported"
    ]

    func append(to bytes: inout [UInt8]) throws {
        let wireType = wirePieceType(type)
        let namespaceID = packID.isEmpty ? "00000000-0000-0000-0000-000000000000" : packID
        guard let pack = UUID(uuidString: namespaceID) else { throw BedrockError.malformed }
        try bytes.appendString(id)
        bytes.appendLittleEndian(UInt32(Self.types.firstIndex(of: wireType) ?? 28))
        bytes.appendUUID(pack)
        bytes.append(isDefault ? 1 : 0)
        try bytes.appendString(productID)
    }
}

private struct Tint: Decodable {
    let pieceType: String
    let colors: [String]

    enum CodingKeys: String, CodingKey {
        case pieceType = "PieceType"
        case colors = "Colors"
    }

    func append(to bytes: inout [UInt8]) throws {
        guard colors.count == 4 else { throw BedrockError.malformed }
        try bytes.appendString(wirePieceType(pieceType))
        for color in colors {
            try appendColor(color, to: &bytes)
        }
    }
}

private func wirePieceType(_ type: String) -> String {
    if type == "persona_hand" { return "hands" }
    return type.hasPrefix("persona_") ? String(type.dropFirst(8)) : type
}

private func decodeBase64(_ value: String?) throws -> Data {
    guard let value, !value.isEmpty else { return Data() }
    guard let bytes = Data(base64Encoded: value) else { throw BedrockError.malformed }
    return bytes
}

private func appendImage(_ value: String?, width: UInt32, height: UInt32, to bytes: inout [UInt8]) throws {
    let image = try decodeBase64(value)
    guard image.count.isMultiple(of: 4), UInt64(width) * UInt64(height) == UInt64(image.count / 4) else {
        throw BedrockError.malformed
    }
    bytes.appendLittleEndian(width)
    bytes.appendLittleEndian(height)
    try bytes.appendVarBytes(image)
}

private func appendColor(_ value: String, alpha: UInt8? = nil, to bytes: inout [UInt8]) throws {
    let text = value.hasPrefix("#") ? value.dropFirst() : value[...]
    if text.isEmpty {
        bytes.append(contentsOf: [0, 0, 0, 0])
        return
    }
    guard let color = UInt32(text, radix: 16) else { throw BedrockError.malformed }
    bytes.append(UInt8(truncatingIfNeeded: color))
    bytes.append(UInt8(truncatingIfNeeded: color >> 8))
    bytes.append(UInt8(truncatingIfNeeded: color >> 16))
    bytes.append(alpha ?? UInt8(truncatingIfNeeded: color >> 24))
}
