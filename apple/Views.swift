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
    static let brand = Color(red: 0.0, green: 0.478, blue: 1.0)
    static let ice = Color(red: 0.949, green: 0.957, blue: 0.973)
    static let sky = Color(red: 0.902, green: 0.949, blue: 1.0)
    static let okGreen = Color(red: 0.145, green: 0.678, blue: 0.376)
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

struct SettingsPanel: View {
    @ObservedObject var session: Session
    @State private var nameInput = ""
    @AppStorage("zhidi.relay") private var customRelay = ""
    @AppStorage("zhidi.autoSavePhotos") private var autoSavePhotos = true
    @AppStorage("zhidi.language") private var language = "system"
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("本机名称", text: $nameInput)
                            .submitLabel(.done)
                            .onSubmit { session.renameDevice(nameInput) }
                        if nameInput.trimmingCharacters(in: .whitespacesAndNewlines) != session.deviceName &&
                            !nameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("保存") { session.renameDevice(nameInput) }
                                .fontWeight(.semibold)
                        }
                    }
                } header: {
                    Text("本机名称")
                } footer: {
                    Text("其他设备在列表里看到的名称，可随时修改。")
                }

                Section {
                    Toggle("收到图片/视频自动存入相册", isOn: $autoSavePhotos)
                    #if !SHARE_EXTENSION
                    Button {
                        dismiss()
                        session.openInboxInFiles()
                    } label: {
                        Label("在「文件」中打开收件目录", systemImage: "folder")
                    }
                    #endif
                } header: {
                    Text("收件设置")
                } footer: {
                    Text("开启后，电脑发来的照片和视频会同时保存到系统相册。")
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

                Section {
                    Picker("语言", selection: $language) {
                        Text("跟随系统").tag("system")
                        Text("中文").tag("zh")
                        Text("English").tag("en")
                    }
                } header: {
                    Text("外观与语言")
                }
            }
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        session.renameDevice(nameInput)
                        dismiss()
                    }
                }
            }
            .onAppear { nameInput = session.deviceName }
            .onDisappear {
                session.renameDevice(nameInput)
                session.reloadRelay()
            }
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
    if p == "windows" || p == "pc" { return "laptopcomputer" }
    if p == "ipados" || peer.name.lowercased().contains("pad") { return "ipad" }
    if p == "android" { return "smartphone" }
    if p == "ios" { return "iphone" }
    return "laptopcomputer"
}

private func platformCaption(_ peer: Device, hasQueue: Bool) -> String {
    if hasQueue { return "点按发送" }
    if let c = peer.contact { return "ID " + String(c.id.prefix(8)) }
    let p = (peer.platform ?? "").lowercased()
    if p == "windows" || p == "pc" { return "点按选文件发给这台电脑" }
    if p == "android" { return "Android · 点按发送" }
    if p == "ipados" { return "iPadOS · 点按发送" }
    return "已配对 · 点按发送"
}

struct SendingView: View {
    @ObservedObject var session: Session
    @State private var showPair = false
    var preparing = false
    var onPickForPeer: ((Device) -> Void)? = nil
    var finished: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Selected files banner
            if let file = session.queue.first {
                HStack(spacing: 12) {
                    Image(systemName: "doc.fill")
                        .font(.title3)
                        .foregroundStyle(Color.brand)
                        .frame(width: 40, height: 40)
                        .background(Color.sky, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.name).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                        Text("\(session.queue.count) 个文件 · " + ByteCountFormatter.string(fromByteCount: session.queue.reduce(Int64(0)) { $0 + $1.size }, countStyle: .file))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !session.extensionMode && !session.busy {
                        Button { session.queue.forEach { $0.discard() }; session.queue = [] } label: {
                            Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.tertiary)
                        }.accessibilityLabel("清空")
                    }
                }
                .padding(14)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
                .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
            }

            if preparing {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在读取分享的文件…").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
            }

            // Live transfer progress card (only while actively sending/receiving)
            if session.busy || session.progress > 0 {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(session.status)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text("\(Int(session.progress * 100))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.brand)
                    }
                    ProgressView(value: session.progress).tint(.brand)
                    if session.busy {
                        HStack {
                            Spacer()
                            Button("取消发送", role: .cancel) { session.cancel() }
                                .font(.caption.weight(.medium))
                        }
                    }
                }
                .padding(14)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
                .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
            } else if let error = session.errorText {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                    Text(error).font(.footnote).foregroundStyle(.red)
                    Spacer()
                    if !session.ready {
                        Button("重新连接") { Task { await session.start() } }.font(.footnote.weight(.semibold))
                    }
                }
                .padding(12)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            } else if let notice = session.completedNotice {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.okGreen)
                    Text(notice).font(.footnote.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                    Spacer()
                    Button { session.completedNotice = nil } label: {
                        Image(systemName: "xmark").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.okGreen.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
            }

            // My Devices header
            HStack {
                Text("我的设备").font(.headline)
                Spacer()
                Button {
                    session.errorText = nil; showPair = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("添加")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.brand)
                }
                .disabled(!session.ready || session.busy)
            }
            .padding(.top, 2)

            if session.peers.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.brand)
                    Text(session.extensionMode ? "首次分享请先添加电脑" : "还没有配对设备")
                        .font(.subheadline.weight(.semibold))
                    Text("在电脑打开直递点「添加设备」，扫码即可配对。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button {
                        session.errorText = nil; showPair = true
                    } label: {
                        Text("添加设备")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 22)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.borderedProminent)
                    .clipShape(Capsule())
                    .disabled(!session.ready || session.busy)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .padding(.horizontal, 16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
                .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
            } else {
                VStack(spacing: 10) {
                    ForEach(session.peers) { peer in peerCard(peer) }
                }
            }
        }
        .sheet(isPresented: $showPair) { PairPanel(session: session, camera: !session.extensionMode, friend: false) }
    }

    @ViewBuilder
    private func peerCard(_ peer: Device) -> some View {
        let canTapDirectly = !session.extensionMode && onPickForPeer != nil
        let isDisabled = preparing || !session.ready || session.busy || (session.queue.isEmpty && !canTapDirectly)
        Button {
            if session.queue.isEmpty {
                onPickForPeer?(peer)
            } else {
                session.send(to: peer, finished: finished)
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: deviceIcon(peer))
                    .font(.title3)
                    .foregroundStyle(Color.brand)
                    .frame(width: 44, height: 44)
                    .background(Color.sky, in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    Text(peer.displayName)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(platformCaption(peer, hasQueue: !session.queue.isEmpty))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: session.queue.isEmpty ? "plus.circle.fill" : "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.brand)
            }
            .padding(14)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .contextMenu { Button("移除配对", role: .destructive) { session.forget(peer) } }
    }
}
