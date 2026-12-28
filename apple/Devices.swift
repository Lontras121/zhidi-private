import Foundation
import CryptoKit
import Valet

struct Contact: Codable, Equatable {
    var id: String
    var name: String
}

struct Account: Codable, Equatable {
    static let recoveryPrefix = "ZD1-"
    var name: String
    var seed: Data

    var id: String {
        guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else { return "" }
        return key.publicKey.rawRepresentation.hex
    }

    static func validNickname(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...24).contains(trimmed.count),
              trimmed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            throw Problem("昵称需为 1 至 24 个可见字符")
        }
        return trimmed
    }

    static func proof(role: String, token: String, host: String, device: String, name: String) -> Data {
        Data(["zhidi/contact/1", role, token, host, device, name].joined(separator: "\n").utf8)
    }

    static func create(name: String, recovery: String = "") throws -> Account {
        let clean = try validNickname(name)
        let code = recovery.trimmingCharacters(in: .whitespacesAndNewlines)
        if code.isEmpty {
            let key = Curve25519.Signing.PrivateKey()
            return Account(name: clean, seed: key.rawRepresentation)
        }
        guard code.hasPrefix(recoveryPrefix),
              let raw = Data(base64url: String(code.dropFirst(recoveryPrefix.count))),
              raw.count == 36 else {
            throw Problem("恢复码格式有误，请核对原设备上的恢复码")
        }
        let seed = Data(raw.prefix(32))
        let check = Data(SHA256.hash(data: seed).prefix(4))
        guard check == Data(raw.suffix(4)) else {
            throw Problem("恢复码格式有误，请核对原设备上的恢复码")
        }
        _ = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
        return Account(name: clean, seed: seed)
    }

    func recoveryCode() -> String {
        let check = Data(SHA256.hash(data: seed).prefix(4))
        return Self.recoveryPrefix + (seed + check).base64url
    }

    func card(role: String, token: String, host: String, device: String) throws -> [String: Any] {
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
        let sig = try key.signature(for: Self.proof(role: role, token: token, host: host, device: device, name: name))
        return ["id": key.publicKey.rawRepresentation.hex, "name": name, "sig": sig.base64url]
    }

    static func verify(_ card: [String: Any], role: String, token: String, host: String, device: String) throws -> Contact {
        guard let rawName = card["name"] as? String,
              let id = card["id"] as? String,
              let sigStr = card["sig"] as? String,
              let pubBytes = Data(hexString: id), pubBytes.count == 32,
              let sigBytes = Data(base64url: sigStr), sigBytes.count == 64 else {
            throw Problem("无法验证对方账号，请重新邀请")
        }
        let cleanName = try validNickname(rawName)
        let pub = try Curve25519.Signing.PublicKey(rawRepresentation: pubBytes)
        let msg = proof(role: role, token: token, host: host, device: device, name: cleanName)
        guard pub.isValidSignature(sigBytes, for: msg) else {
            throw Problem("无法验证对方账号，请重新邀请")
        }
        return Contact(id: id.lowercased(), name: cleanName)
    }
}

struct Profile: Codable {
    var identity: Data
    var name: String
    var peers: [Device]
    var account: Account?
}

/// One identity per installation. Free signing may not grant a shared Keychain group.
enum Vault {
    private static let item = "zhidi.identity.v1"
    private static let storage: Valet? = {
        guard let id = Identifier(nonEmpty: "ZhidiDevice") else { return nil }
        let store = Valet.valet(with: id, accessibility: .whenUnlockedThisDeviceOnly)
        return store.canAccessKeychain() ? store : nil
    }()

    private static func protectedFile() throws -> URL {
        var folder = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        ).appendingPathComponent("Device", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        return folder.appendingPathComponent("pairing.bin")
    }

    static func read() throws -> Profile? {
        let previous = try protectedFile()
        if FileManager.default.fileExists(atPath: previous.path) {
            return try JSONDecoder().decode(Profile.self, from: Data(contentsOf: previous))
        }
        guard let storage else { return nil }
        do {
            let bytes = try storage.object(forKey: item)
            return try JSONDecoder().decode(Profile.self, from: bytes)
        } catch KeychainError.itemNotFound {
            return nil
        }
    }

    static func write(_ profile: Profile) throws {
        let bytes = try JSONEncoder().encode(profile)
        let file = try protectedFile()
        if let storage, !FileManager.default.fileExists(atPath: file.path) {
            try storage.setObject(bytes, forKey: item)
        } else {
            try bytes.write(to: file, options: [.atomic, .completeFileProtection])
        }
    }
}
