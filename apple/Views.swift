import UIKit
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CoreImage
import CoreImage.CIFilterBuiltins

#if !SHARE_EXTENSION
import CodeScanner
#endif

extension Color {
    static let brand = Color(red: 0.024, green: 0.455, blue: 0.910)
    static let ice = Color(red: 0.961, green: 0.969, blue: 0.984)
    static let sky = Color(red: 0.906, green: 0.949, blue: 1.0)
}

private func makeQRImage(_ text: String) -> UIImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    let ctx = CIContext()
    guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
    return UIImage(cgImage: cg)
}

struct AccountPanel: View {
    @ObservedObject var session: Session
    var onInviteFriend: () -> Void
    @State private var name = ""
    @State private var recovery = ""
    @State private var restoreMode = false
    @State private var showRecovery = false
    @AppStorage("zhidi.relay") private var customRelay = ""
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let acc = session.account {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(acc.name).font(.title3.bold())
                            Text("ID " + String(acc.id.prefix(12))).font(.footnote).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                        Button {
                            dismiss()
                            onInviteFriend()
                        } label: {
                            Label("邀请或添加亲友", systemImage: "person.badge.plus")
                        }
                    }
                    Section {
                        Button(showRecovery ? "隐藏恢复码" : "查看本人恢复码") {
                            showRecovery.toggle()
                        }
                        if showRecovery {
                            Text("请私下保存，切勿转发给任何人。").font(.footnote).foregroundStyle(.red)
                            Text(acc.recoveryCode())
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    } footer: {
                        Text("恢复码能在其他设备恢复账号身份。联系人按设备保存，不随账号同步。")
                    }
                } else {
                    Section {
                        TextField("昵称", text: $name)
                        if restoreMode {
                            SecureField("本人恢复码", text: $recovery)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                        }
                        Button(restoreMode ? "恢复账号" : "创建账号") {
                            session.createAccount(name: name, recovery: restoreMode ? recovery : "")
                            if session.errorText == nil { dismiss() }
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (restoreMode && recovery.trimmingCharacters(in: .whitespaces).isEmpty))
                        Button(restoreMode ? "使用新账号" : "用本人恢复码登录") {
                            restoreMode.toggle()
                        }
                    } header: {
                        Text("账号用于和亲友互传。自己的设备可以直接配对。")
                    }
                }
                if let error = session.errorText {
                    Section { Text(error).foregroundStyle(.red) }
                }
                Section {
                    TextField("https://relay.example.com", text: $customRelay)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                } header: {
                    Text("自定义中继（可选）")
                } footer: {
                    Text("留空使用默认公共中继；填写自建地址后若不可达会自动回退。")
                }
            }
            .navigationTitle("我的账号").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }.tint(.brand)
    }
}

struct PairPanel: View {
    @ObservedObject var session: Session
    @State private var code = ""
    @State private var image: PhotosPickerItem?
    @State private var showMyCode = false
    @Environment(\.dismiss) var dismiss
    let camera: Bool
    var friend: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                if showMyCode, let inv = session.activeInvite {
                    Section {
                        if let qrImg = makeQRImage(inv.ticket) {
                            HStack {
                                Spacer()
                                Image(uiImage: qrImg)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 210, height: 210)
                                Spacer()
                            }.padding(.vertical, 8)
                        }
                        HStack {
                            Spacer()
                            Text(inv.code)
                                .font(.system(.title2, design: .monospaced).bold())
                                .foregroundStyle(Color.brand)
                                .textSelection(.enabled)
                            Spacer()
                        }
                        Button("改为扫对方的码") {
                            showMyCode = false
                            session.dismissInvite()
                        }
                    } header: {
                        Text("一次性二维码")
                    } footer: {
                        Text(friend ? "对方输入后，请在本页核对亲友账号。" : "只给自己的设备使用，5 分钟内一次有效。")
                    }
                } else {
                    Section {
                        if camera {
                            #if !SHARE_EXTENSION
                            let expectedPrefix = friend ? Session.friendPrefix : Session.ownPrefix
                            CodeScannerView(codeTypes: [.qr], scanMode: .continuous, scanInterval: 3) { result in
                                if case .success(let hit) = result, hit.string.hasPrefix(expectedPrefix) {
                                    code = hit.string
                                    submit()
                                }
                            }.frame(height: 208).clipShape(RoundedRectangle(cornerRadius: 14))
                            #endif
                        }
                        PhotosPicker(selection: $image, matching: .images) {
                            Label("从照片识别配对码", systemImage: "qrcode.viewfinder")
                        }.onChange(of: image) { _, item in
                            Task {
                                guard let data = try? await item?.loadTransferable(type: Data.self), let img = CIImage(data: data),
                                      let reader = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]),
                                      let result = reader.features(in: img).compactMap({ ($0 as? CIQRCodeFeature)?.messageString }).first else {
                                    session.errorText = "图片中没有有效的二维码"; return
                                }
                                code = result; submit()
                            }
                        }
                        TextField(friend ? "输入 12 位亲友邀请码或完整码" : "输入 12 位短码或完整配对码", text: $code)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Button("确认配对", action: submit).disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || session.busy || !session.ready)
                        if !session.extensionMode {
                            Button(friend ? "生成亲友邀请" : "显示本机配对码") {
                                session.startInvite(friend: friend)
                                if session.activeInvite != nil { showMyCode = true }
                            }
                        }
                    } header: {
                        Text(friend ? "双方使用各自账号。每次收件都需要确认。" : "电脑端打开直递，点「添加设备」")
                    } footer: {
                        Text(friend ? "仅向信任的亲友发送一次性邀请码。" : "只与自己的设备配对。设备都在线时可以随时互发。")
                    }
                }
                if session.busy { ProgressView("正在连接…") }
                if let error = session.errorText { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(friend ? "添加亲友" : "添加设备").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("返回") { session.dismissInvite(); dismiss() } } }
            .onChange(of: session.pairedCount) { _, _ in
                if showMyCode { showMyCode = false; dismiss() }
            }
            .onDisappear { session.dismissInvite() }
        }.tint(.brand)
    }

    func submit() {
        guard !session.busy, session.ready else { return }
        Task { await session.pair(code, friend: friend); if session.errorText == nil { dismiss() } }
    }
}

private func deviceIcon(_ peer: Device) -> String {
    if peer.contact != nil { return "person.crop.circle.fill" }
    let p = (peer.platform ?? "").lowercased()
    if p == "windows" || p == "pc" { return "desktopcomputer" }
    if p == "ipados" || peer.name.lowercased().contains("pad") { return "ipad" }
    if p == "android" { return "smartphone" }
    if p == "ios" { return "iphone" }
    return "desktopcomputer"
}

struct SendingView: View {
    @ObservedObject var session: Session
    @State private var showPair = false
    @State private var pairFriend = false
    @State private var showAccount = false
    var preparing = false
    var finished: () -> Void = {}

    private var ownPeers: [Device] { session.peers.filter { $0.contact == nil } }
    private var friendPeers: [Device] { session.peers.filter { $0.contact != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let file = session.queue.first {
                HStack(spacing: 13) {
                    Image(systemName: "doc.fill").font(.title2).foregroundStyle(Color.brand)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(file.name).font(.headline).lineLimit(2).truncationMode(.middle)
                        Text("\(session.queue.count) 个文件 · " + ByteCountFormatter.string(fromByteCount: session.queue.reduce(Int64(0)) { $0 + $1.size }, countStyle: .file))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !session.extensionMode && !session.busy {
                        Button { session.queue.forEach { $0.discard() }; session.queue = [] } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.accessibilityLabel("清空")
                    }
                }
                .padding()
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.black.opacity(0.06), lineWidth: 1))
            }
            if preparing { ProgressView("正在读取分享的文件…") }
            if !session.ready && session.errorText != nil { Button("重新连接") { Task { await session.start() } } }
            if session.busy || session.progress > 0 { ProgressView(value: session.progress).tint(.brand) }
            if let e = session.errorText { Text(e).font(.callout).foregroundStyle(.red) }
            else { Text(session.status).font(.subheadline).foregroundStyle(.secondary).lineLimit(3) }
            if session.busy { Button("取消发送", role: .cancel) { session.cancel() } }

            HStack {
                Text("我的设备").font(.title3.bold())
                Spacer()
                Button {
                    session.errorText = nil; pairFriend = false; showPair = true
                } label: { Label("添加", systemImage: "plus") }
                .disabled(!session.ready || session.busy)
            }
            if ownPeers.isEmpty && friendPeers.isEmpty {
                Text(session.extensionMode
                     ? "首次分享请先添加电脑。若系统将主程序与分享菜单隔离，可在这里单独配对，文件会保留在本页。"
                     : "打开电脑上的直递，点击「添加设备」，用这台设备扫描二维码或输入短码。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(ownPeers) { peer in peerCard(peer) }

            if !session.extensionMode || !friendPeers.isEmpty {
                HStack {
                    Text("亲友").font(.title3.bold())
                    Spacer()
                    if !session.extensionMode {
                        Button {
                            session.errorText = nil
                            if session.account == nil { showAccount = true }
                            else { pairFriend = true; showPair = true }
                        } label: { Label("邀请亲友", systemImage: "person.badge.plus") }
                        .disabled(!session.ready || session.busy)
                    }
                }.padding(.top, 4)
                ForEach(friendPeers) { peer in peerCard(peer) }
            }

            if !session.peers.isEmpty {
                Text("优先直连。连接受限时通过公共服务加密转发，请保持发送页面打开。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $showPair) { PairPanel(session: session, camera: !session.extensionMode, friend: pairFriend) }
        .sheet(isPresented: $showAccount) {
            AccountPanel(session: session) {
                pairFriend = true
                showPair = true
            }
        }
    }

    @ViewBuilder
    private func peerCard(_ peer: Device) -> some View {
        Button {
            session.send(to: peer, finished: finished)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: deviceIcon(peer))
                    .font(.title2)
                    .foregroundStyle(Color.brand)
                    .frame(width: 40, height: 40)
                    .background(Color.sky, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(peer.displayName).font(.headline).foregroundStyle(.primary).lineLimit(1)
                    if let c = peer.contact {
                        Text("ID " + String(c.id.prefix(10))).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(session.queue.isEmpty ? "已配对" : "点按发送").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "paperplane.fill").font(.body).foregroundStyle(Color.brand)
            }
            .padding(14)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.black.opacity(0.06), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(preparing || session.queue.isEmpty || !session.ready || session.busy)
        .contextMenu { Button("移除配对", role: .destructive) { session.forget(peer) } }
    }
}
