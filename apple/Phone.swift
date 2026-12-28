import SwiftUI
import UIKit
import QuickLook
import UniformTypeIdentifiers
import PhotosUI
import CoreTransferable

@main
struct ZhidiApp: App {
    @StateObject private var session = Session()
    @AppStorage("zhidi.language") private var language = "system"
    var body: some Scene {
        WindowGroup {
            MainTabRoot(session: session).tint(.brand)
                .environment(\.locale, zhidiLocale(language))
                .task { Pickup.clean(); await session.start() }
        }
    }
}

private struct MediaFile: Transferable {
    let file: Entry
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { data in MediaFile(file: try Pickup.stage(data.file)) }
        FileRepresentation(importedContentType: .image) { data in MediaFile(file: try Pickup.stage(data.file)) }
    }
}

private struct PreviewItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct QuickLookSheet: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator { Coordinator(url: url) }
    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return UINavigationController(rootViewController: controller)
    }
    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        private var accessed = false
        private let folder: URL?
        init(url: URL) {
            self.url = url
            self.folder = try? Storage.selected()
            self.accessed = self.folder?.startAccessingSecurityScopedResource() ?? false
        }
        deinit {
            if accessed { folder?.stopAccessingSecurityScopedResource() }
        }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

private struct TextSendSheet: View {
    @ObservedObject var session: Session
    var targetPeer: Device?
    @State private var text = ""
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    Button {
                        if let clip = UIPasteboard.general.string, !clip.isEmpty {
                            text = clip
                        }
                    } label: {
                        Label("粘贴剪贴板", systemImage: "doc.on.clipboard")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.sky, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.brand)

                    if !text.isEmpty {
                        Button("清空") { text = "" }
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                    }
                }

                TextEditor(text: $text)
                    .font(.body)
                    .padding(12)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.black.opacity(0.08), lineWidth: 1))
                    .frame(minHeight: 200)

                if let peer = targetPeer ?? (session.peers.count == 1 ? session.peers.first : nil) {
                    Button {
                        session.stageText(text)
                        if session.errorText == nil {
                            session.send(to: peer)
                            dismiss()
                        }
                    } label: {
                        Label("直接发送给 \(peer.displayName)", systemImage: "paperplane.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.busy)
                } else {
                    Button {
                        session.stageText(text)
                        if session.errorText == nil { dismiss() }
                    } label: {
                        Label("加入待发送队列", systemImage: "plus.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.busy)
                }

                Spacer()
            }
            .padding(18)
            .background(Color.ice.ignoresSafeArea())
            .navigationTitle("发送文本 / 剪贴板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            .onAppear {
                if text.isEmpty, let clip = UIPasteboard.general.string, !clip.isEmpty {
                    text = clip
                }
            }
        }.tint(.brand)
    }
}

struct MainTabRoot: View {
    @ObservedObject var session: Session
    @State private var selectedTab = 0
    @AppStorage("zhidi.language") private var language = "system"
    @Environment(\.scenePhase) var phase

    var body: some View {
        TabView(selection: $selectedTab) {
            SendTabView(session: session, onOpenSettings: { selectedTab = 2 })
                .tabItem { Label("发送", systemImage: "paperplane.fill") }
                .tag(0)

            ReceiveTabView(session: session)
                .tabItem { Label("接收", systemImage: "tray.and.arrow.down.fill") }
                .badge(session.received.count > 0 ? session.received.count : 0)
                .tag(1)

            SettingsTabView(session: session)
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
                .tag(2)
        }
        .environment(\.locale, zhidiLocale(language))
        .onChange(of: phase) { _, p in
            if p == .active { session.reloadFiles() }
        }
    }
}

private struct ActionTile: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
            .padding(14)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
            .shadow(color: Color.black.opacity(0.045), radius: 10, y: 3)
        }
        .buttonStyle(.plain)
    }
}

private struct SendTabView: View {
    @ObservedObject var session: Session
    var onOpenSettings: () -> Void
    @State private var files = false
    @State private var showPhotos = false
    @State private var showText = false
    @State private var showPair = false
    @State private var pendingPeer: Device? = nil
    @State private var showPickChoice = false
    @State private var selected: [PhotosPickerItem] = []
    @State private var preparing = false
    @AppStorage("zhidi.relay") private var customRelay = ""

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Hero device & network status banner
                    Button(action: onOpenSettings) {
                        HStack(spacing: 14) {
                            Image(systemName: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
                                .font(.title2.weight(.medium))
                                .foregroundStyle(.white)
                                .frame(width: 46, height: 46)
                                .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(session.deviceName)
                                        .font(.headline)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Circle()
                                        .fill(session.ready ? Color.green : Color.orange)
                                        .frame(width: 8, height: 8)
                                }
                                Text(customRelay.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                     ? "优先直连 · 默认公共中继"
                                     : "优先直连 · 自建中继已开启")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.88))
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "slider.horizontal.3")
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        .padding(16)
                        .background(
                            LinearGradient(
                                colors: [Color.brand, Color(red: 0.16, green: 0.36, blue: 0.92)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 22)
                        )
                        .shadow(color: Color.brand.opacity(0.24), radius: 12, y: 5)
                    }
                    .buttonStyle(.plain)

                    // Tactile 2x2 Quick Action Grid (inspired by LocalSend)
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        ActionTile(
                            icon: "photo.on.rectangle.angled",
                            tint: .brand,
                            title: "照片与视频",
                            subtitle: "相册多选原图视频"
                        ) {
                            pendingPeer = nil
                            showPhotos = true
                        }

                        ActionTile(
                            icon: "folder.fill",
                            tint: .indigoTint,
                            title: "选取文件",
                            subtitle: "PDF、文档、压缩包"
                        ) {
                            pendingPeer = nil
                            files = true
                        }

                        ActionTile(
                            icon: "doc.text.fill",
                            tint: .okGreen,
                            title: "发文本 / 剪贴板",
                            subtitle: "一键发文字或链接"
                        ) {
                            pendingPeer = nil
                            showText = true
                        }

                        ActionTile(
                            icon: "qrcode.viewfinder",
                            tint: .amberTint,
                            title: "添加设备",
                            subtitle: "扫码或输 12 位短码"
                        ) {
                            session.errorText = nil
                            showPair = true
                        }
                    }
                    .disabled(preparing || session.busy)

                    // Queue, live progress & large device cards
                    SendingView(session: session, preparing: preparing, onPickForPeer: { peer in
                        pendingPeer = peer
                        showPickChoice = true
                    })
                }
                .frame(maxWidth: 640)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Color.ice.ignoresSafeArea())
            .navigationTitle("直递")
            .photosPicker(isPresented: $showPhotos, selection: $selected, maxSelectionCount: 100, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
            .sheet(isPresented: $showText) {
                TextSendSheet(session: session, targetPeer: pendingPeer)
            }
            .sheet(isPresented: $showPair) {
                PairPanel(session: session, camera: true, friend: false)
            }
            .confirmationDialog(
                pendingPeer.map { "发给 \($0.displayName)" } ?? "选择要发送的内容",
                isPresented: $showPickChoice,
                titleVisibility: .visible
            ) {
                Button("照片和视频") { showPhotos = true }
                Button("选取文件") { files = true }
                Button("发文本 / 剪贴板") { showText = true }
                Button("取消", role: .cancel) { pendingPeer = nil }
            }
            .fileImporter(isPresented: $files, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                do { load(try result.get()) } catch { pendingPeer = nil; session.errorText = "读取失败，请确认文件已下载" }
            }
            .onOpenURL { url in load([url]) }
            .onChange(of: selected) { _, items in
                if items.isEmpty { return }
                let autoTarget = pendingPeer
                pendingPeer = nil
                preparing = true
                Task {
                    defer { preparing = false; selected = [] }
                    for item in items {
                        do { if let f = try await item.loadTransferable(type: MediaFile.self) { session.queue.append(f.file) } }
                        catch { session.errorText = "部分媒体未能读取，请确认原件在本机。" }
                    }
                    if let target = autoTarget, !session.queue.isEmpty {
                        session.send(to: target)
                    }
                }
            }
        }
    }

    func load(_ urls: [URL]) {
        let autoTarget = pendingPeer
        pendingPeer = nil
        preparing = true
        Task {
            defer { preparing = false }
            for url in urls {
                do {
                    let result = try await Task.detached { try Pickup.stage(url) }.value
                    session.queue.append(result)
                } catch { session.errorText = "无法读取这个文件，请等文件下载完成再重试。" }
            }
            if let target = autoTarget, !session.queue.isEmpty {
                session.send(to: target)
            }
        }
    }
}

private struct ReceiveTabView: View {
    @ObservedObject var session: Session
    @State private var filter = 0 // 0=all, 1=media, 2=docs
    @State private var previewItem: PreviewItem? = nil
    @State private var choosingFolder = false
    @State private var pulse = false
    @AppStorage("zhidi.autoSavePhotos") private var autoSavePhotos = true

    private var filteredFiles: [URL] {
        switch filter {
        case 1: return session.received.filter { session.isMediaFile($0) }
        case 2: return session.received.filter { !session.isMediaFile($0) }
        default: return session.received
        }
    }

    private func iconAndTint(for url: URL) -> (String, Color) {
        let ext = url.pathExtension.lowercased()
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .image) { return ("photo.fill", .indigoTint) }
            if type.conforms(to: .movie) { return ("video.fill", .amberTint) }
            if type.conforms(to: .pdf) { return ("doc.richtext.fill", .red) }
            if type.conforms(to: .archive) { return ("doc.zipper", .okGreen) }
        }
        return ("doc.fill", .brand)
    }

    private func formatMeta(_ url: URL) -> String {
        let meta = session.fileMeta(url)
        let sizeStr = ByteCountFormatter.string(fromByteCount: meta.size, countStyle: .file)
        if let d = meta.date {
            let fmt = DateFormatter()
            fmt.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "MM-dd HH:mm"
            return "\(sizeStr) · \(fmt.string(from: d))"
        }
        return sizeStr
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // Animated radar receive status card (inspired by LocalSend / AirDrop)
                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .stroke(Color.brand.opacity(pulse ? 0.05 : 0.25), lineWidth: 2)
                                .frame(width: pulse ? 108 : 76, height: pulse ? 108 : 76)
                            Circle()
                                .fill(Color.sky)
                                .frame(width: 72, height: 72)
                            Image(systemName: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
                                .font(.system(size: 30, weight: .medium))
                                .foregroundStyle(Color.brand)
                        }
                        .frame(height: 112)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
                                pulse = true
                            }
                        }

                        VStack(spacing: 4) {
                            Text(session.deviceName)
                                .font(.title3.bold())
                            Text(session.progress > 0 ? session.status : (session.ready ? "等待接收文件 · 保持本页打开" : "正在连接网络…"))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        if session.progress > 0 {
                            ProgressView(value: session.progress)
                                .tint(.brand)
                                .padding(.horizontal, 12)
                        }

                        HStack(spacing: 10) {
                            Button {
                                session.openInboxInFiles()
                            } label: {
                                Label("打开文件夹", systemImage: "arrow.up.forward.app.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                            }
                            .buttonStyle(.borderedProminent)
                            .clipShape(RoundedRectangle(cornerRadius: 14))

                            Button {
                                autoSavePhotos.toggle()
                            } label: {
                                Label(autoSavePhotos ? "自动存相册：开" : "自动存相册：关",
                                      systemImage: autoSavePhotos ? "photo.badge.checkmark.fill" : "photo")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(autoSavePhotos ? Color.okGreen : .secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(autoSavePhotos ? Color.okGreen.opacity(0.12) : Color.ice,
                                                in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 24))
                    .shadow(color: Color.black.opacity(0.045), radius: 10, y: 3)

                    // Filter & Folder header
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("已收文件（\(filteredFiles.count)）")
                                .font(.headline)
                            Spacer()
                            Menu {
                                Button { session.openInboxInFiles() } label: { Label("在「文件」中打开", systemImage: "folder") }
                                Button { choosingFolder = true } label: { Label("更改接收文件夹", systemImage: "folder.badge.gearshape") }
                                Button { session.setInbox(nil) } label: { Label("恢复直递默认目录", systemImage: "arrow.uturn.backward") }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "folder")
                                    Text(session.inboxName).lineLimit(1)
                                    Image(systemName: "chevron.down").font(.caption2)
                                }
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Color.brand)
                            }
                            .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
                                if case .success(let url) = result { session.setInbox(url) }
                            }
                        }

                        Picker("筛选", selection: $filter) {
                            Text("全部").tag(0)
                            Text("图片视频").tag(1)
                            Text("文档").tag(2)
                        }
                        .pickerStyle(.segmented)

                        if filteredFiles.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "tray")
                                    .font(.system(size: 34))
                                    .foregroundStyle(.tertiary)
                                Text("暂无文件")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text("从电脑发来的文件会保存在「\(session.inboxName)」，可一键跳转系统「文件」管理。")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 34)
                            .padding(.horizontal, 16)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(filteredFiles.prefix(50).enumerated()), id: \.element) { idx, url in
                                    let style = iconAndTint(for: url)
                                    HStack(spacing: 12) {
                                        Button { previewItem = PreviewItem(url: url) } label: {
                                            HStack(spacing: 12) {
                                                Image(systemName: style.0)
                                                    .font(.title3)
                                                    .foregroundStyle(style.1)
                                                    .frame(width: 40, height: 40)
                                                    .background(style.1.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                                                VStack(alignment: .leading, spacing: 3) {
                                                    Text(url.lastPathComponent)
                                                        .font(.subheadline.weight(.medium))
                                                        .foregroundStyle(.primary)
                                                        .lineLimit(1)
                                                        .truncationMode(.middle)
                                                    Text(formatMeta(url))
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)

                                        ShareLink(item: url) {
                                            Image(systemName: "square.and.arrow.up")
                                                .font(.body)
                                                .foregroundStyle(Color.brand)
                                                .padding(8)
                                        }

                                        Menu {
                                            Button { previewItem = PreviewItem(url: url) } label: { Label("预览", systemImage: "eye") }
                                            Button { session.openInboxInFiles() } label: { Label("在「文件」中打开", systemImage: "folder") }
                                            if session.isMediaFile(url) {
                                                Button { session.saveToPhotos(url) } label: { Label("存入相册", systemImage: "photo.badge.plus") }
                                            }
                                            Divider()
                                            Button(role: .destructive) { session.deleteReceived(url) } label: { Label("删除文件", systemImage: "trash") }
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .font(.body)
                                                .foregroundStyle(.secondary)
                                                .padding(8)
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    if idx < min(filteredFiles.count, 50) - 1 {
                                        Divider().padding(.leading, 66)
                                    }
                                }
                            }
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
                            .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
                        }
                    }
                }
                .frame(maxWidth: 640)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Color.ice.ignoresSafeArea())
            .navigationTitle("接收")
            .refreshable { session.reloadFiles() }
            .sheet(item: $previewItem) { item in
                QuickLookSheet(url: item.url).ignoresSafeArea()
            }
        }
    }
}

private struct SettingsTabView: View {
    @ObservedObject var session: Session
    @State private var nameInput = ""
    @State private var showMyQR = false
    @State private var choosingFolder = false
    @State private var testingRelay = false
    @State private var relayTestResult: String? = nil
    @State private var relayTestOk = true
    @AppStorage("zhidi.relay") private var customRelay = ""
    @AppStorage("zhidi.autoSavePhotos") private var autoSavePhotos = true
    @AppStorage("zhidi.language") private var language = "system"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
                            .font(.title2)
                            .foregroundStyle(Color.brand)
                            .frame(width: 48, height: 48)
                            .background(Color.sky, in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("本机名称", text: $nameInput)
                                .font(.headline)
                                .submitLabel(.done)
                                .onSubmit { session.renameDevice(nameInput) }
                            Text("其他设备在列表里看到的名称")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if nameInput.trimmingCharacters(in: .whitespacesAndNewlines) != session.deviceName &&
                            !nameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("保存") { session.renameDevice(nameInput) }
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .padding(.vertical, 4)

                    Button {
                        showMyQR = true
                    } label: {
                        Label("展示本机配对二维码 / 短码", systemImage: "qrcode")
                    }
                    .disabled(!session.ready)
                } header: {
                    Text("本机设备")
                }

                Section {
                    Toggle("收到图片/视频自动存入相册", isOn: $autoSavePhotos)
                    Button {
                        choosingFolder = true
                    } label: {
                        HStack {
                            Label("接收文件夹", systemImage: "folder")
                            Spacer()
                            Text(session.inboxName).foregroundStyle(.secondary)
                        }
                    }
                    .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
                        if case .success(let url) = result { session.setInbox(url) }
                    }
                    Button {
                        session.openInboxInFiles()
                    } label: {
                        Label("在系统「文件」中打开目录", systemImage: "arrow.up.forward.app")
                    }
                } header: {
                    Text("收件与相册")
                } footer: {
                    Text("开启自动存相册后，电脑发来的照片和视频会同时保存到系统「照片」。")
                }

                Section {
                    HStack {
                        TextField("https://relay.example.com", text: $customRelay)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            .onChange(of: customRelay) { _, _ in
                                session.reloadRelay()
                                relayTestResult = nil
                            }
                        if !customRelay.isEmpty {
                            Button {
                                customRelay = ""
                                session.reloadRelay()
                                relayTestResult = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        testingRelay = true
                        relayTestResult = nil
                        session.reloadRelay()
                        Task {
                            let (ok, _, msg) = await Bridge.testRelayLatency()
                            relayTestOk = ok
                            relayTestResult = msg
                            testingRelay = false
                        }
                    } label: {
                        HStack {
                            Label("测试中继连通性与延迟", systemImage: "bolt.horizontal.circle")
                            Spacer()
                            if testingRelay { ProgressView() }
                        }
                    }
                    .disabled(testingRelay)

                    if let res = relayTestResult {
                        HStack(spacing: 8) {
                            Image(systemName: relayTestOk ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(relayTestOk ? Color.okGreen : .orange)
                            Text(res)
                                .font(.footnote)
                                .foregroundStyle(relayTestOk ? Color.okGreen : .orange)
                        }
                    }
                } header: {
                    Text("跨网中继加速")
                } footer: {
                    Text("当前生效：\(Bridge.relayHostDisplay)。留空使用公共中继；自建中继不可达时自动回退。")
                }

                Section {
                    Picker("语言", selection: $language) {
                        Text("跟随系统").tag("system")
                        Text("中文").tag("zh")
                        Text("English").tag("en")
                    }
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("直递 1.7.0").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("语言与关于")
                }
            }
            .navigationTitle("设置")
            .onAppear { nameInput = session.deviceName }
            .onDisappear {
                session.renameDevice(nameInput)
                session.reloadRelay()
            }
            .sheet(isPresented: $showMyQR) {
                PairPanel(session: session, camera: true, friend: false, startWithMyCode: true)
            }
        }
    }
}
