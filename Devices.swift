import Foundation
import Valet

struct Profile:Codable {
    var identity:Data
    var name:String
    var peers:[Device]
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
