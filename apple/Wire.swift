import Foundation
import CryptoKit
import IrohLib
import Security

struct Problem: LocalizedError {
    let text: String
    init(_ s: String) { text = s }
    var errorDescription: String? { text }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
    var base64url: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    init?(base64url: String) {
        var s = base64url.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while !s.count.isMultiple(of: 4) { s += "=" }
        self.init(base64Encoded: s)
    }
    init?(hexString: String) {
        let chars = Array(hexString)
        guard chars.count.isMultiple(of: 2) else { return nil }
        var out = Data(capacity: chars.count / 2)
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(chars[i...i+1]), radix: 16) else { return nil }
            out.append(byte)
        }
        self = out
    }
    static func randomBytes(_ count: Int) throws -> Data {
        var buffer = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &buffer) == errSecSuccess else { throw Problem("请稍后再试") }
        return Data(buffer)
    }
    func mac(_ message: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: self)))
    }
}

struct Device: Codable, Identifiable {
    var id: String
    var name: String
    var ips: [String]
    var relay: String
    var key: Data?
    var platform: String?
    var contact: Contact?

    var displayName: String { contact?.name ?? name }

    init(id: String, name: String, ips: [String], relay: String, key: Data? = nil, platform: String? = nil, contact: Contact? = nil) {
        self.id = id; self.name = name; self.ips = ips; self.relay = relay
        self.key = key; self.platform = platform; self.contact = contact
    }
    init(_ object: [String: Any]) throws {
        guard let id = object["id"] as? String, id.count == 64, id.allSatisfy({ $0.isHexDigit }) else { throw Problem("无效的设备标识") }
        _ = try EndpointId.fromString(s: id)
        self.id = id
        self.name = String((object["name"] as? String ?? "电脑").prefix(36))
        self.ips = Array((object["ips"] as? [String] ?? []).filter(Self.local).prefix(8))
        let url = object["relay"] as? String ?? ""
        if let u = URL(string: url), u.scheme == "https", let host = u.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
           [".iroh.link", ".iroh.network", ".iroh.computer", ".n0.computer"].contains(where: { host.hasSuffix($0) }) {
            self.relay = url
        } else {
            self.relay = ""
        }
        if let p = object["platform"] as? String, !p.isEmpty {
            self.platform = String(p.prefix(16))
        } else if object["rtc"] as? Bool == true {
            self.platform = "windows"
        }
    }
    static func local(_ addr: String) -> Bool {
        let a = addr.split(separator: ":")
        guard a.count == 2, let port = UInt16(a[1]), port > 0 else { return false }
        let p = a[0].split(separator: ".").compactMap { UInt8($0) }
        return p.count == 4 && (p[0] == 10 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168))
    }
    var publicInfo: [String: Any] {
        var info: [String: Any] = ["id": id, "name": name, "ips": ips, "relay": relay]
        if let platform, !platform.isEmpty { info["platform"] = platform }
        return info
    }
}

private final class ResultGate<T>: @unchecked Sendable {
    private var continuation: CheckedContinuation<T, Error>?
    private let lock = NSLock()
    init(_ c: CheckedContinuation<T, Error>) { continuation = c }
    func finish(_ r: Result<T, Error>) {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        c?.resume(with: r)
    }
}

func timed<T>(_ seconds: UInt64, _ body: @escaping () async throws -> T) async throws -> T {
    try Task.checkCancellation()
    return try await withCheckedThrowingContinuation { continuation in
        let gate = ResultGate(continuation)
        let work = Task {
            do { gate.finish(.success(try await body())) }
            catch { gate.finish(.failure(error)) }
        }
        Task {
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            gate.finish(.failure(Problem("对方没有响应，请确认设备在线")))
            work.cancel()
        }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum Codes {
    static let label = "zhidi/desktop-invite/1"
    static let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    static func generate() -> String {
        let raw = (try? Data.randomBytes(12)) ?? Data((0..<12).map { _ in UInt8.random(in: 0...255) })
        let chars = raw.map { letters[Int($0) & 31] }
        return stride(from: 0, to: 12, by: 4).map { String(chars[$0..<$0+4]) }.joined(separator: "-")
    }

    private static func key(for code: String) throws -> Data {
        let compact = code.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard compact.count == 12, compact.allSatisfy({ letters.contains($0) }) else {
            throw Problem("请输入 12 位短码，或粘贴完整配对码")
        }
        return Data(SHA256.hash(data: Data((label + "/" + compact).utf8)))
    }

    static func fetch(_ code: String) async throws -> String {
        let k = try key(for: code)
        let data = try await Bridge.exchange(key: k, label: label, body: nil, timeout: 23)
        guard let ticket = String(data: data, encoding: .utf8) else { throw Problem("配对码无效") }
        return ticket
    }

    static func offer(code: String, ticket: String, until deadline: Date) async {
        guard let k = try? key(for: code) else { return }
        let payload = Data(ticket.utf8)
        while !Task.isCancelled && Date() < deadline {
            do {
                _ = try await Bridge.exchange(key: k, label: label, body: payload, timeout: 55)
                return
            } catch {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }
}

final class Bridge {
    static let defaultRelay = "https://ppng.io/zd-"
    static var relayBase: String {
        if let custom = UserDefaults.standard.string(forKey: "zhidi.relay")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty,
           let u = URL(string: custom), u.scheme == "https", u.host != nil {
            let trimmed = custom.hasSuffix("/") ? String(custom.dropLast()) : custom
            return trimmed.hasSuffix("/zd-") ? trimmed : trimmed + "/zd-"
        }
        return defaultRelay
    }

    static let http: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpMaximumConnectionsPerHost = 16
        cfg.httpCookieStorage = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForResource = 130
        return URLSession(configuration: cfg, delegate: NoRedirect(), delegateQueue: nil)
    }()
    private let material: Data
    private let dest: String
    private let sid: Data
    private let server: Bool
    private var tx: Int
    private var rx = 0
    private var outgoing = Data()
    private var buffered = Data()
    private var position = 0

    init(key: Data, dest: String, incoming: Data? = nil) throws {
        guard key.count == 32 else { throw Problem("需要重新配对") }
        self.material = key; self.dest = dest
        if let incoming {
            guard incoming.count >= 20 && incoming.count <= 17000 else { throw Problem("邀请无效") }
            sid = Data(incoming.prefix(16))
            buffered = Data(incoming.dropFirst(16))
            server = true; tx = 0
        } else {
            sid = try Data.randomBytes(16); server = false; tx = -1
        }
    }
    static func receive(key: Data, dest: String) async throws -> Bridge {
        let data = try await exchange(key: key, label: "in/" + dest, body: nil, timeout: 105)
        return try Bridge(key: key, dest: dest, incoming: data)
    }
    private static func exchangeOnce(base: String, key: Data, label: String, body: Data?, timeout: TimeInterval) async throws -> Data {
        guard key.count == 32, let url = URL(string: base + key.mac(label).hex) else { throw Problem("需要重新配对") }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let aad = Data(label.utf8)
        let k = SymmetricKey(data: key)
        if let body {
            request.httpMethod = "POST"
            guard let encoded = try AES.GCM.seal(body, using: k, authenticating: aad).combined else { throw Problem("无法保护数据") }
            request.httpBody = encoded
        }
        let (bytes, res) = try await http.data(for: request)
        guard (res as? HTTPURLResponse)?.statusCode == 200, bytes.count <= 2_621_440 else { throw Problem("转发服务暂时不可用，请重试") }
        if body != nil { return Data() }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: bytes), using: k, authenticating: aad)
    }
    static func exchange(key: Data, label: String, body: Data?, timeout: TimeInterval) async throws -> Data {
        let primary = relayBase
        if primary == defaultRelay {
            return try await exchangeOnce(base: defaultRelay, key: key, label: label, body: body, timeout: timeout)
        }
        do {
            return try await exchangeOnce(base: primary, key: key, label: label, body: body, timeout: min(timeout, body != nil ? 12 : timeout))
        } catch {
            try Task.checkCancellation()
            return try await exchangeOnce(base: defaultRelay, key: key, label: label, body: body, timeout: timeout)
        }
    }
    func write(_ data: Data) async throws {
        outgoing.append(data)
        if outgoing.count >= 2_097_152 { try await flush() }
    }
    func flush() async throws {
        if outgoing.isEmpty { return }
        let label = tx < 0 ? "in/" + dest : sid.hex + (server ? "/b/" : "/a/") + String(tx)
        let payload = tx < 0 ? sid + outgoing : outgoing
        outgoing = Data(); tx += 1
        _ = try await Self.exchange(key: material, label: label, body: payload, timeout: tx == 0 ? 22 : 55)
    }
    func read(_ n: Int) async throws -> Data {
        try await flush()
        if position == buffered.count {
            let label = sid.hex + (server ? "/a/" : "/b/") + String(rx)
            rx += 1
            buffered = try await Self.exchange(key: material, label: label, body: nil, timeout: 60)
            position = 0
            guard !buffered.isEmpty else { throw Problem("连接中断") }
        }
        let end = min(position + n, buffered.count)
        defer { position = end }
        return buffered.subdata(in: position..<end)
    }
}

final class Channel {
    static let alpn = Data("zhidi/file/1".utf8)
    let conn: Connection?
    private let bi: BiStream?
    private let bridge: Bridge?
    var route: String {
        if let path = conn?.paths().first(where: { $0.isSelected }) { return path.isRelay ? "中继" : "直连" }
        return bridge != nil ? "加密转发" : "直连"
    }
    init(_ conn: Connection, _ bi: BiStream) { self.conn = conn; self.bi = bi; bridge = nil }
    init(_ bridge: Bridge) { self.bridge = bridge; conn = nil; bi = nil }
    static func connect(_ ep: Endpoint, _ peer: Device) async throws -> Channel {
        let id = try EndpointId.fromString(s: peer.id)
        let addr = EndpointAddr(id: id, relayUrl: peer.relay.isEmpty ? nil : peer.relay, addresses: peer.ips)
        do {
            let c = try await timed(6) { try await ep.connect(addr: addr, alpn: alpn) }
            guard c.remoteId() == id else { throw Problem("设备标识不匹配") }
            return Channel(c, try await c.openBi())
        } catch {
            try Task.checkCancellation()
            guard let k = peer.key else { throw error }
            return Channel(try Bridge(key: k, dest: peer.id))
        }
    }
    func write(_ data: Data) async throws {
        try Task.checkCancellation()
        if let bi { try await bi.send().writeAll(buf: data) }
        else if let bridge { try await bridge.write(data) }
    }
    func packet(_ values: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: values)
        guard data.count <= 16384 else { throw Problem("消息过长") }
        var n = UInt32(data.count).bigEndian
        let prefix = withUnsafeBytes(of: &n) { Data($0) }
        try await write(prefix + data)
    }
    func read(_ n: Int) async throws -> Data {
        try Task.checkCancellation()
        if let bi {
            let data = try await bi.recv().read(sizeLimit: UInt32(n))
            if data.isEmpty { throw Problem("连接已中断") }
            return data
        }
        if let bridge { return try await bridge.read(n) }
        throw Problem("连接不可用")
    }
    func exact(_ n: Int) async throws -> Data {
        var data = Data()
        while data.count < n { data.append(try await read(n - data.count)) }
        return data
    }
    func message() async throws -> [String: Any] {
        let size = try await exact(4).reduce(0) { ($0 << 8) | Int($1) }
        guard size > 0, size <= 16384 else { throw Problem("消息格式无效") }
        let body = try await exact(size)
        guard let msg = try JSONSerialization.jsonObject(with: body) as? [String: Any] else { throw Problem("消息格式无效") }
        if let error = msg["error"] as? String { throw Problem(String(error.prefix(120))) }
        return msg
    }
    func finish() async throws {
        if let bi { try await bi.send().finish() }
        if let bridge { try await bridge.flush() }
    }
    func waitStopped() async {
        if let bi { _ = try? await timed(8) { try await bi.send().stopped() } }
    }
    func close() { try? conn?.close(errorCode: 0, reason: Data()) }
}
