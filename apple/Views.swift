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
    static let indigoTint = Color(red: 0.345, green: 0.337, blue: 0.839)
    static let amberTint = Color(red: 0.961, green: 0.569, blue: 0.114)
}

func makeQRImage(_ text: String) -> UIImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    let ctx = CIContext()
    guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
    return UIImage(cgImage: cg)
}

struct PairPanel: View {
    @ObservedObject var session: Session
    @State private var code = ""
    @State private var image: PhotosPickerItem?
    @State private var showMyCode = false
    @Environment(\.dismiss) var dismiss
    let camera: Bool
    var friend: Bool = false
    var startWithMyCode: Bool = false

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
                                    .frame(width: 220, height: 220)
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
                        Text("只给自己的设备使用，5 分钟内一次有效。")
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
                            }.frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 16))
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
                        TextField("输入 12 位短码或完整配对码", text: $code)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Button("确认配对", action: submit)
                            .fontWeight(.semibold)
                            .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || session.busy || !session.ready)
                        if !session.extensionMode {
                            Button("显示本机配对码") {
                                session.startInvite(friend: friend)
                                if session.activeInvite != nil { showMyCode = true }
                            }
                        }
                    } header: {
                        Text("电脑端打开直递，点「添加设备」")
                    } footer: {
                        Text("只与自己的设备配对。设备都在线时可以随时互发。")
                    }
                }
                if session.busy { ProgressView("正在连接…") }
                if let error = session.errorText { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("添加设备").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("返回") { session.dismissInvite(); dismiss() } } }
            .onAppear {
                if startWithMyCode && !session.extensionMode {
                    session.startInvite(friend: friend)
                    if session.activeInvite != nil { showMyCode = true }
                }
            }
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
    let p = (peer.platform ?? "").lowercased()
    if p == "windows" || p == "pc" { return "laptopcomputer" }
    if p == "ipados" || peer.name.lowercased().contains("pad") { return "ipad" }
    if p == "android" { return "smartphone" }
    if p == "ios" { return "iphone" }
    return "laptopcomputer"
}

private func platformBadge(_ peer: Device) -> String {
    let p = (peer.platform ?? "").lowercased()
    if p == "windows" || p == "pc" { return "Windows 电脑" }
    if p == "ipados" || peer.name.lowercased().contains("pad") { return "iPad" }
    if p == "android" { return "Android" }
    if p == "ios" { return "iPhone" }
    return "已配对设备"
}

struct SendingView: View {
    @ObservedObject var session: Session
    @State private var showPair = false
    var preparing = false
    var onPickForPeer: ((Device) -> Void)? = nil
    var finished: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Selected queue card (shows up to 3 files + total size + individual remove)
            if !session.queue.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("待发送（\(session.queue.count) 个文件）", systemImage: "tray.and.arrow.up.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.brand)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: session.queue.reduce(Int64(0)) { $0 + $1.size }, countStyle: .file))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if !session.extensionMode && !session.busy {
                            Button("清空") {
                                session.queue.forEach { $0.discard() }
                                session.queue = []
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.leading, 8)
                        }
                    }

                    ForEach(session.queue.prefix(3)) { entry in
                        HStack(spacing: 10) {
                            Image(systemName: "doc.fill")
                                .font(.callout)
                                .foregroundStyle(Color.brand)
                                .frame(width: 30, height: 30)
                                .background(Color.sky, in: RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name).font(.subheadline).lineLimit(1).truncationMode(.middle)
                                Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !session.extensionMode && !session.busy {
                                Button { session.removeQueueItem(entry) } label: {
                                    Image(systemName: "minus.circle.fill").foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }

                    if session.queue.count > 3 {
                        Text("还有 \(session.queue.count - 3) 个文件…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if !session.busy && !session.peers.isEmpty {
                        Text("点按下方任意设备卡片立即发送")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.brand)
                            .padding(.top, 2)
                    }
                }
                .padding(16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.brand.opacity(0.22), lineWidth: 1.5))
                .shadow(color: Color.brand.opacity(0.06), radius: 10, y: 3)
            }

            if preparing {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("正在准备所选文件…").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
            }

            // Live transfer progress card
            if session.busy || session.progress > 0 {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "arrow.up.arrow.down.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Color.brand)
                        Text(session.status)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text("\(Int(session.progress * 100))%")
                            .font(.subheadline.monospacedDigit().bold())
                            .foregroundStyle(Color.brand)
                    }
                    ProgressView(value: session.progress)
                        .tint(.brand)
                        .scaleEffect(x: 1, y: 1.4, anchor: .center)
                    if session.busy {
                        HStack {
                            Text("传输中请保持屏幕开启")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("取消发送", role: .cancel) { session.cancel() }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(Color.red.opacity(0.10), in: Capsule())
                        }
                    }
                }
                .padding(16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
                .shadow(color: Color.black.opacity(0.05), radius: 10, y: 3)
            } else if let error = session.errorText {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(error).font(.footnote).foregroundStyle(.red)
                    Spacer()
                    if !session.ready {
                        Button("重连") { Task { await session.start() } }.font(.footnote.weight(.semibold))
                    }
                }
                .padding(14)
                .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
            } else if let notice = session.completedNotice {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Color.okGreen)
                    Text(notice).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                    Spacer()
                    Button { session.completedNotice = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.okGreen.opacity(0.11), in: RoundedRectangle(cornerRadius: 16))
            }

            // Section header
            HStack {
                Text("我的设备").font(.title3.bold())
                Spacer()
                Button {
                    session.errorText = nil; showPair = true
                } label: {
                    Label("添加设备", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.brand)
                }
                .disabled(!session.ready || session.busy)
            }
            .padding(.top, 4)

            if session.peers.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.system(size: 44))
                        .foregroundStyle(Color.brand)
                        .padding(16)
                        .background(Color.sky, in: Circle())
                    Text(session.extensionMode ? "首次分享请先添加电脑" : "还没有配对设备")
                        .font(.headline)
                    Text("打开电脑上的直递，点「添加设备」，用这台设备扫码或输入 12 位短码即可。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button {
                        session.errorText = nil; showPair = true
                    } label: {
                        Label("扫码添加第一台设备", systemImage: "qrcode.viewfinder")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .disabled(!session.ready || session.busy)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 22))
                .shadow(color: Color.black.opacity(0.04), radius: 10, y: 3)
            } else {
                VStack(spacing: 12) {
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
        let hasQueue = !session.queue.isEmpty
        Button {
            if hasQueue {
                session.send(to: peer, finished: finished)
            } else {
                onPickForPeer?(peer)
            }
        } label: {
            HStack(spacing: 15) {
                Image(systemName: deviceIcon(peer))
                    .font(.title2)
                    .foregroundStyle(hasQueue ? .white : Color.brand)
                    .frame(width: 52, height: 52)
                    .background(hasQueue ? Color.brand : Color.sky, in: RoundedRectangle(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 4) {
                    Text(peer.displayName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(platformBadge(peer))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(hasQueue ? "点击立即发出" : "点击选内容发送")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.brand)
                    }
                }
                Spacer()
                Image(systemName: hasQueue ? "paperplane.circle.fill" : "chevron.right.circle.fill")
                    .font(.title2)
                    .foregroundStyle(hasQueue ? Color.brand : Color.brand.opacity(0.28))
            }
            .padding(16)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
            .shadow(color: Color.black.opacity(0.045), radius: 10, y: 3)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .contextMenu {
            Button("移除配对", role: .destructive) { session.forget(peer) }
        }
    }
}
