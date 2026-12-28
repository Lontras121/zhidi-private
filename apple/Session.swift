import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import IrohLib
import CryptoKit
#if !SHARE_EXTENSION
import Photos
#endif

struct PendingPrompt: Identifiable {
    let id = UUID()
    let contact: Contact
    let fileName: String?
    let size: Int64
}

struct ActiveInvite {
    let ticket: String
    let code: String
    let token: String
    let friend: Bool
    let expires: Date
}

@MainActor
final class Session: ObservableObject {
    static let ownPrefix = "zhidi:1:"
    static let friendPrefix = "zhidi:f1:"

    @Published var peers: [Device] = []
    @Published var queue: [Entry] = []
    @Published var account: Account?
    @Published var deviceName = "iPhone"
    @Published var status = "正在启动"
    @Published var progress: Double = 0
    @Published var busy = false
    @Published var ready = false
    @Published var received: [URL] = []
    @Published var inboxName = "直递"
    @Published var errorText: String?
    @Published var prompt: PendingPrompt?
    @Published var activeInvite: ActiveInvite?
    @Published var pairedCount = 0
    @Published var completedNotice: String?

    private func keepAwake(_ on: Bool) {
        #if !SHARE_EXTENSION
        UIApplication.shared.isIdleTimerDisabled = on
        #endif
    }

    func setInbox(_ url: URL?) {
        do {
            try Storage.choose(url)
            inboxName = url?.lastPathComponent ?? "直递"
            errorText = nil
            reloadFiles()
        } catch { errorText = "无法保存到这个位置，请选择本机的下载文件夹。" }
    }

    private var profile: Profile?
    private var ep: Endpoint?
    private var job: Task<Void, Never>?
    private var loop: Task<Void, Never>?
    private var watchers = [String: Task<Void, Never>]()
    private var inviteWatcher: Task<Void, Never>?
    private var offerTask: Task<Void, Never>?
    private var promptContinuation: CheckedContinuation<Bool, Never>?
    private var inflight = Set<String>()
    private var reviewing = false
    let extensionMode: Bool

    init(extensionMode: Bool = false) { self.extensionMode = extensionMode }

    private var currentPlatform: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios"
    }

    private func myPublicInfo() -> [String: Any] {
        guard let ep, let p = profile else { return [:] }
        let usable = ep.addr().directAddresses().filter(Device.local)
        let v6 = usable.filter { $0.hasPrefix("[") }
        let v4 = usable.filter { !$0.hasPrefix("[") }
        return Device(
            id: ep.id().description,
            name: p.name,
            ips: Array((v6 + v4).prefix(10)),
            relay: ep.addr().relayUrl() ?? "",
            platform: currentPlatform
        ).publicInfo
    }

    func start() async {
        if ready { return }
        do {
            let p: Profile
            if let saved = try Vault.read() { p = saved }
            else {
                let model = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
                p = Profile(identity: SecretKey.generate().toBytes(), name: model + (extensionMode ? " 分享" : ""), peers: [], account: nil)
                try Vault.write(p)
            }
            profile = p; peers = p.peers; account = p.account; deviceName = p.name
            let ep = try await Endpoint.bind(options: EndpointOptions(preset: presetN0(), secretKey: p.identity, alpns: [Channel.alpn]))
            self.ep = ep; ready = true; errorText = nil; status = "选择设备即可发送"
            if !extensionMode {
                reloadFiles(); listen()
                loop = Task { [weak self] in
                    while !Task.isCancelled, let inc = await ep.acceptNext() {
                        Task { [weak self] in
                            do {
                                let c = try await inc.accept().connect()
                                let remoteId = c.remoteId().description
                                let channel = Channel(c, try await timed(20) { try await c.acceptBi() })
                                await self?.handleChannel(channel, remoteId: remoteId)
                            } catch {}
                        }
                    }
                }
            }
        } catch {
            #if targetEnvironment(simulator)
            errorText = String(describing: error)
            #else
            errorText = "设备初始化失败。请解锁设备并允许直递使用本地网络。"
            #endif
            status = "未连接"
        }
    }

    func stageText(_ text: String, title: String = "") {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { errorText = "请输入或粘贴要发送的文本"; return }
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zhidi-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fmt = DateFormatter()
            fmt.dateFormat = "HHmmss"
            let base = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "文本-\(fmt.string(from: Date())).txt"
                : (title.hasSuffix(".txt") ? title : title + ".txt")
            let fileURL = dir.appendingPathComponent(base)
            try Data(clean.utf8).write(to: fileURL, options: .atomic)
            queue.append(Entry(url: fileURL, name: base, temp: true))
            errorText = nil
        } catch {
            errorText = "无法创建临时文本文件"
        }
    }

    func removeQueueItem(_ entry: Entry) {
        queue.removeAll { $0.id == entry.id }
        entry.discard()
    }

    func fileMeta(_ url: URL) -> (size: Int64, date: Date?) {
        let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return (Int64(vals?.fileSize ?? 0), vals?.contentModificationDate)
    }

    func renameDevice(_ newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var p = profile else { return }
        p.name = String(trimmed.prefix(24))
        do {
            try Vault.write(p)
            profile = p; deviceName = p.name; errorText = nil
        } catch { fail(error) }
    }

    func createAccount(name: String, recovery: String = "") {
        guard var p = profile else { return }
        do {
            guard p.account == nil else { throw Problem("当前设备已经有账号") }
            let acc = try Account.create(name: name, recovery: recovery)
            p.account = acc
            try Vault.write(p)
            profile = p; account = acc; errorText = nil; status = "账号已就绪"
        } catch { fail(error) }
    }

    func startInvite(friend: Bool) {
        guard let ep, ready else { return }
        if friend && account == nil {
            errorText = "请先创建或恢复账号"
            return
        }
        dismissInvite()
        do {
            let rawToken = try Data.randomBytes(32)
            let token = rawToken.base64url
            var payload = myPublicInfo()
            payload["token"] = token
            if friend, let acc = account {
                let me = ep.id().description
                payload["profile"] = try acc.card(role: "invite", token: token, host: me, device: me)
            }
            let json = try JSONSerialization.data(withJSONObject: payload)
            let ticket = (friend ? Self.friendPrefix : Self.ownPrefix) + json.base64url
            let code = Codes.generate()
            let expires = Date().addingTimeInterval(300)
            let inv = ActiveInvite(ticket: ticket, code: code, token: token, friend: friend, expires: expires)
            activeInvite = inv
            errorText = nil

            let myId = ep.id().description
            inviteWatcher = Task { [weak self] in
                while !Task.isCancelled && Date() < expires {
                    do {
                        let pipe = try await Bridge.receive(key: rawToken, dest: myId)
                        try Task.checkCancellation()
                        await self?.handleChannel(Channel(pipe), remoteId: nil)
                    } catch {
                        if Task.isCancelled { return }
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                    }
                }
            }
            offerTask = Task {
                await Codes.offer(code: code, ticket: ticket, until: expires)
            }
        } catch { fail(error) }
    }

    func dismissInvite() {
        activeInvite = nil
        inviteWatcher?.cancel(); inviteWatcher = nil
        offerTask?.cancel(); offerTask = nil
    }

    func answerPrompt(_ accept: Bool) {
        prompt = nil
        let cont = promptContinuation
        promptContinuation = nil
        cont?.resume(returning: accept)
    }

    private func approve(contact: Contact, fileName: String?, size: Int64) async -> Bool {
        if promptContinuation != nil { return false }
        prompt = PendingPrompt(contact: contact, fileName: fileName, size: size)
        return await withCheckedContinuation { cont in
            promptContinuation = cont
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 35_000_000_000)
                if self?.promptContinuation != nil {
                    self?.answerPrompt(false)
                }
            }
        }
    }

    func reloadRelay() {
        for task in watchers.values { task.cancel() }
        watchers.removeAll()
        listen()
    }

    func listen() {
        guard !extensionMode, let ep else { return }
        for peer in peers where watchers[peer.id] == nil {
            guard let key = peer.key else { continue }
            watchers[peer.id] = Task { [weak self] in
                while !Task.isCancelled {
                    do {
                        let pipe = try await Bridge.receive(key: key, dest: ep.id().description)
                        try Task.checkCancellation()
                        if self?.peers.first(where: { $0.id == peer.id })?.key == key {
                            await self?.handleChannel(Channel(pipe), remoteId: peer.id)
                        }
                    } catch {
                        if Task.isCancelled { return }
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                    }
                }
            }
        }
    }

    func reloadFiles() {
        if let selected = try? Storage.selected() {
            inboxName = selected.lastPathComponent
            let accessed = selected.startAccessingSecurityScopedResource()
            defer { if accessed { selected.stopAccessingSecurityScopedResource() } }
            if let fs = try? Storage.manager.contentsOfDirectory(at: selected, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles) {
                received = fs.filter { !$0.hasDirectoryPath }.sorted {
                    ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >
                    ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                }
            } else {
                received = []
            }
            return
        }
        inboxName = "直递"
        if let d = try? Storage.destination(), let fs = try? Storage.manager.contentsOfDirectory(at: d, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles) {
            received = fs.filter { !$0.hasDirectoryPath }.sorted {
                ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >
                ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }
        }
    }

    func isMediaFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie)
    }

    func deleteReceived(_ url: URL) {
        let selected = try? Storage.selected()
        let accessed = selected?.startAccessingSecurityScopedResource() ?? false
        defer { if accessed { selected?.stopAccessingSecurityScopedResource() } }
        do {
            try Storage.manager.removeItem(at: url)
            reloadFiles()
        } catch {
            errorText = "无法删除文件"
        }
    }

    #if !SHARE_EXTENSION
    func openInboxInFiles() {
        guard let folder = (try? Storage.selected()) ?? (try? Storage.destination()) else { return }
        let fileStr = folder.absoluteString
        let targetStr = fileStr.hasPrefix("file://") ? "shareddocuments://" + fileStr.dropFirst(7) : fileStr
        if let url = URL(string: targetStr) {
            UIApplication.shared.open(url)
        }
    }

    func saveToPhotos(_ url: URL, silent: Bool = false) {
        guard let type = UTType(filenameExtension: url.pathExtension),
              type.conforms(to: .image) || type.conforms(to: .movie) else { return }
        let isVideo = type.conforms(to: .movie)
        let selected = try? Storage.selected()
        Task {
            let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard auth == .authorized || auth == .limited else {
                if !silent { errorText = "请在系统设置中允许直递添加照片" }
                return
            }
            let accessed = selected?.startAccessingSecurityScopedResource() ?? false
            defer { if accessed { selected?.stopAccessingSecurityScopedResource() } }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    if isVideo {
                        PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                    } else {
                        PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                    }
                }
                if !silent { completedNotice = "已存入相册 · " + url.lastPathComponent }
            } catch {
                if !silent { errorText = "存入相册失败" }
            }
        }
    }
    #endif

    private func handleChannel(_ ch: Channel, remoteId: String?) async {
        defer { ch.close() }
        do {
            let header = try await ch.message()
            if header["op"] as? String == "pair" {
                try await authorize(header: header, ch: ch, remoteId: remoteId)
                return
            }
            guard let remoteId, let peer = peers.first(where: { $0.id == remoteId }) else {
                throw Problem("请先配对")
            }
            if let contact = peer.contact {
                let name = header["name"] as? String ?? ""
                let size = (header["size"] as? NSNumber)?.int64Value ?? 0
                let ok = await approve(contact: contact, fileName: name, size: size)
                guard ok else { throw Problem("对方拒绝接收或等待超时") }
                guard peers.contains(where: { $0.id == peer.id }) else { throw Problem("联系人已移除") }
            }
            let id = peer.id + ":" + (header["name"] as? String ?? "")
            guard inflight.insert(id).inserted else { throw Problem("正在接收同名文件") }
            defer { inflight.remove(id) }
            let path = try await Transfer.receive(ch, peer: peer, header: header, update: meter())
            #if !SHARE_EXTENSION
            let autoSave = UserDefaults.standard.object(forKey: "zhidi.autoSavePhotos") as? Bool ?? true
            if autoSave && isMediaFile(path) {
                saveToPhotos(path, silent: true)
            }
            #endif
            reloadFiles(); progress = 0; status = "已保存 · " + path.lastPathComponent; completedNotice = "已保存 · " + path.lastPathComponent
        } catch {
            try? await ch.packet(["error": error.localizedDescription])
            try? await ch.finish()
            fail(error)
        }
    }

    private func authorize(header: [String: Any], ch: Channel, remoteId: String?) async throws {
        guard let ep, var p = profile, let inv = activeInvite, Date() < inv.expires else {
            throw Problem("配对码无效或已过期")
        }
        guard let token = header["token"] as? String, token == inv.token,
              let rawPeer = header["peer"] as? [String: Any] else {
            throw Problem("配对码无效或已过期")
        }
        var incoming = try Device(rawPeer)
        let myId = ep.id().description
        guard incoming.id != myId, (remoteId == nil || remoteId == incoming.id) else {
            throw Problem("设备身份不符")
        }
        let hasProfile = header["profile"] != nil
        guard inv.friend == hasProfile, !reviewing else {
            throw Problem("请使用对应的设备码或亲友邀请码")
        }
        var reply: [String: Any] = ["peer": myPublicInfo()]
        if inv.friend {
            guard let acc = p.account, let cardDict = header["profile"] as? [String: Any] else {
                throw Problem("请先创建账号")
            }
            let other = try Account.verify(cardDict, role: "join", token: token, host: myId, device: incoming.id)
            guard other.id != acc.id else { throw Problem("自己的账号请通过「添加设备」连接") }
            if let existing = p.peers.first(where: { $0.id == incoming.id }), existing.contact?.id != other.id {
                throw Problem("此设备已有其他配对，请先移除原配对")
            }
            reviewing = true
            let approved = await approve(contact: other, fileName: nil, size: 0)
            reviewing = false
            guard approved else { throw Problem("对方拒绝添加或等待超时") }
            guard activeInvite?.token == token, Date() < inv.expires else { throw Problem("邀请已关闭") }
            incoming.contact = other
            reply["profile"] = try acc.card(role: "invite", token: token, host: myId, device: myId)
        } else if p.peers.first(where: { $0.id == incoming.id })?.contact != nil {
            throw Problem("请先移除亲友配对")
        }
        guard let keyData = Data(base64url: token), keyData.count == 32 else { throw Problem("配对码不完整") }
        incoming.key = keyData.mac("bind/" + incoming.id + "/" + myId)
        p.peers.removeAll { $0.id == incoming.id }
        p.peers.append(incoming)
        try Vault.write(p)
        profile = p; peers = p.peers
        dismissInvite()
        watchers.removeValue(forKey: incoming.id)?.cancel()
        listen()
        try await ch.packet(reply)
        try await ch.finish()
        await ch.waitStopped()
        pairedCount += 1
        status = "已配对 · " + incoming.displayName
    }

    func meter() -> Meter {
        return { [weak self] name, fraction in Task { @MainActor in self?.status = name; self?.progress = fraction } }
    }

    func finish() {
        dismissInvite()
        answerPrompt(false)
        job?.cancel(); loop?.cancel()
        for task in watchers.values { task.cancel() }
        if let ep { Task { try? await ep.close() } }
        for file in queue { file.discard() }
    }

    func forget(_ device: Device) {
        guard var p = profile else { return }
        p.peers.removeAll { $0.id == device.id }
        do { try Vault.write(p); profile = p; peers = p.peers; watchers.removeValue(forKey: device.id)?.cancel() } catch { fail(error) }
    }

    func fail(_ error: Error) {
        errorText = (error as? Problem)?.text ?? "传输未完成。请确认两台设备都已打开直递并允许联网，再试一次。"
        status = "需要重试"; busy = false
    }

    func pair(_ raw: String, friend: Bool = false) async {
        guard let ep, var p = profile, !busy else { return }
        if friend && p.account == nil {
            errorText = "请先创建账号"
            return
        }
        busy = true; status = friend ? "等待对方确认…" : "正在配对"; errorText = nil
        defer { busy = false }
        do {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let code = trimmed.hasPrefix("zhidi:") ? trimmed : try await Codes.fetch(trimmed)
            let prefix = friend ? Self.friendPrefix : Self.ownPrefix
            guard code.hasPrefix(prefix), code.count <= 4096,
                  let data = Data(base64url: String(code.dropFirst(prefix.count))),
                  let q = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = q["token"] as? String, let key = Data(base64url: token), key.count == 32 else {
                throw Problem(friend ? "请使用亲友邀请码" : "请使用自己设备的配对码")
            }
            var device = try Device(q); device.key = key
            let myId = ep.id().description
            guard device.id != myId else { throw Problem("这是本机的配对码") }
            var req: [String: Any] = ["op": "pair", "token": token, "peer": myPublicInfo()]
            var expectedContact: Contact?
            if friend {
                guard let acc = p.account, let cardDict = q["profile"] as? [String: Any] else {
                    throw Problem("邀请码缺少亲友信息")
                }
                let card = try Account.verify(cardDict, role: "invite", token: token, host: device.id, device: device.id)
                guard card.id != acc.id else { throw Problem("自己的账号请通过「添加设备」连接") }
                if let existing = p.peers.first(where: { $0.id == device.id }), existing.contact?.id != card.id {
                    throw Problem("此设备已有其他配对，请先移除原配对")
                }
                expectedContact = card
                req["profile"] = try acc.card(role: "join", token: token, host: device.id, device: myId)
            } else if p.peers.first(where: { $0.id == device.id })?.contact != nil {
                throw Problem("请先移除亲友配对")
            }
            let link = try await Channel.connect(ep, device)
            defer { link.close() }
            try await link.packet(req)
            try await link.finish()
            let msg = try await link.message()
            guard let rawPeer = msg["peer"] as? [String: Any] else { throw Problem("请刷新配对码") }
            var pc = try Device(rawPeer)
            guard pc.id == device.id else { throw Problem("设备不匹配") }
            if friend {
                guard let cardDict = msg["profile"] as? [String: Any],
                      let confirmed = try? Account.verify(cardDict, role: "invite", token: token, host: device.id, device: device.id),
                      confirmed == expectedContact else {
                    throw Problem("亲友身份不匹配")
                }
                pc.contact = confirmed
            }
            pc.key = key.mac("bind/" + myId + "/" + pc.id)
            if pc.bridge == nil { pc.bridge = device.bridge }
            if let inherited = pc.bridge, UserDefaults.standard.string(forKey: "zhidi.relay")?.isEmpty ?? true {
                UserDefaults.standard.set(inherited.replacingOccurrences(of: "/zd-", with: ""), forKey: "zhidi.relay")
            }
            p.peers.removeAll { $0.id == pc.id }; p.peers.append(pc)
            try Vault.write(p); profile = p; peers = p.peers
            watchers.removeValue(forKey: pc.id)?.cancel()
            listen(); pairedCount += 1; status = "已配对 · " + pc.displayName
        } catch { fail(error) }
    }

    func cancel() { job?.cancel(); status = "正在取消" }

    func send(to peer: Device, finished: @escaping () -> Void = {}) {
        guard !queue.isEmpty, let ep, !busy else { return }
        busy = true; progress = 0; errorText = nil; completedNotice = nil; status = "正在连接 · " + peer.displayName
        keepAwake(true)
        job = Task {
            defer { keepAwake(false) }
            do {
                while let file = queue.first {
                    try Task.checkCancellation()
                    try await Transfer.send(file, peer: peer, ep: ep, update: meter())
                    if queue.first?.id == file.id { queue.removeFirst() }
                    file.discard()
                }
                progress = 0; status = "已送达 · " + peer.displayName; completedNotice = "已送达 · " + peer.displayName; busy = false; finished()
            } catch is CancellationError { progress = 0; status = "已取消"; busy = false }
            catch { progress = 0; fail(error) }
        }
    }
}
