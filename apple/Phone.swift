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
            Dashboard(session: session).tint(.brand)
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

struct Dashboard: View {
    @ObservedObject var session: Session
    @State private var files = false
    @State private var showPhotos = false
    @State private var choosingFolder = false
    @State private var showAccount = false
    @State private var showFriendPair = false
    @State private var pendingPeer: Device? = nil
    @State private var showPickChoice = false
    @State private var previewItem: PreviewItem? = nil
    @State private var selected: [PhotosPickerItem] = []
    @State private var preparing = false
    @AppStorage("zhidi.language") private var language = "system"
    @Environment(\.scenePhase) var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if session.queue.isEmpty {
                        HStack(spacing: 12) {
                            Button {
                                pendingPeer = nil
                                showPhotos = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "photo.on.rectangle.angled")
                                    Text("照片视频").lineLimit(1).minimumScaleFactor(0.85)
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                                .background(Color.brand, in: RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.plain)

                            Button {
                                pendingPeer = nil
                                files = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "folder.fill").foregroundStyle(Color.brand)
                                    Text("选取文件").lineLimit(1).minimumScaleFactor(0.85).foregroundStyle(.primary)
                                }
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                                .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
                            }
                            .buttonStyle(.plain)
                        }
                        .disabled(preparing || session.busy)
                    }

                    SendingView(session: session, preparing: preparing, onPickForPeer: { peer in
                        pendingPeer = peer
                        showPickChoice = true
                    })

                    // Inbox section with 1-tap Open in Files, QuickLook preview, Save to Photos, and Delete
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Text("收件箱").font(.headline)
                            Spacer()
                            Button {
                                session.openInboxInFiles()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.forward.app")
                                    Text("打开文件夹")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.brand)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.sky, in: Capsule())
                            }
                            .buttonStyle(.plain)

                            Menu {
                                Button { session.openInboxInFiles() } label: {
                                    Label("在「文件」中打开", systemImage: "folder")
                                }
                                Button { choosingFolder = true } label: {
                                    Label("更改接收文件夹", systemImage: "folder.badge.gearshape")
                                }
                                Button { session.setInbox(nil) } label: {
                                    Label("恢复直递默认目录", systemImage: "arrow.uturn.backward")
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                            .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
                                if case .success(let url) = result { session.setInbox(url) }
                            }
                        }

                        if session.received.isEmpty {
                            Button {
                                session.openInboxInFiles()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "folder").foregroundStyle(Color.brand)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("保存位置：\(session.inboxName)")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text("点击可直接跳转到系统「文件」App 查看")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.plain)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(session.received.prefix(30).enumerated()), id: \.element) { idx, url in
                                    HStack(spacing: 12) {
                                        Button {
                                            previewItem = PreviewItem(url: url)
                                        } label: {
                                            HStack(spacing: 12) {
                                                Image(systemName: session.isMediaFile(url) ? "photo.fill" : "doc.fill")
                                                    .foregroundStyle(Color.brand)
                                                    .frame(width: 22)
                                                Text(url.lastPathComponent)
                                                    .font(.subheadline)
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                Spacer()
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)

                                        ShareLink(item: url) {
                                            Image(systemName: "square.and.arrow.up")
                                                .font(.subheadline)
                                                .foregroundStyle(Color.brand)
                                                .padding(6)
                                        }

                                        Menu {
                                            Button { previewItem = PreviewItem(url: url) } label: {
                                                Label("预览", systemImage: "eye")
                                            }
                                            Button { session.openInboxInFiles() } label: {
                                                Label("在「文件」中打开", systemImage: "folder")
                                            }
                                            if session.isMediaFile(url) {
                                                Button { session.saveToPhotos(url) } label: {
                                                    Label("存入相册", systemImage: "photo.badge.plus")
                                                }
                                            }
                                            Divider()
                                            Button(role: .destructive) { session.deleteReceived(url) } label: {
                                                Label("删除文件", systemImage: "trash")
                                            }
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                                .padding(6)
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    if idx < min(session.received.count, 30) - 1 {
                                        Divider().padding(.leading, 48)
                                    }
                                }
                            }
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                            .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
                        }
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: 620)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .background(Color.ice.ignoresSafeArea())
            .navigationTitle("直递")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        session.errorText = nil
                        showAccount = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "person.circle")
                            if let name = session.account?.name {
                                Text(name).font(.subheadline).lineLimit(1)
                            }
                        }
                    }.disabled(!session.ready)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(session.ready ? Color.okGreen : Color.orange)
                            .frame(width: 8, height: 8)
                        LanguageMenu()
                    }
                }
            }
            .environment(\.locale, zhidiLocale(language))
            .photosPicker(isPresented: $showPhotos, selection: $selected, maxSelectionCount: 100, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
            .confirmationDialog(
                pendingPeer.map { "发给 \($0.displayName)" } ?? "选择要发送的内容",
                isPresented: $showPickChoice,
                titleVisibility: .visible
            ) {
                Button("照片和视频") { showPhotos = true }
                Button("选取文件") { files = true }
                Button("取消", role: .cancel) { pendingPeer = nil }
            }
            .sheet(item: $previewItem) { item in
                QuickLookSheet(url: item.url).ignoresSafeArea()
            }
            .sheet(isPresented: $showAccount) {
                AccountPanel(session: session) { showFriendPair = true }
            }
            .sheet(isPresented: $showFriendPair) {
                PairPanel(session: session, camera: true, friend: true)
            }
            .alert(
                session.prompt?.fileName == nil ? "亲友邀请确认" : "收到亲友文件",
                isPresented: Binding(get: { session.prompt != nil }, set: { if !$0 { session.answerPrompt(false) } })
            ) {
                Button(session.prompt?.fileName == nil ? "同意" : "接收") { session.answerPrompt(true) }
                Button("拒绝", role: .cancel) { session.answerPrompt(false) }
            } message: {
                if let p = session.prompt {
                    if let name = p.fileName {
                        Text("\(p.contact.name) (ID \(String(p.contact.id.prefix(10))))\n\(name) · \(ByteCountFormatter.string(fromByteCount: p.size, countStyle: .file))")
                    } else {
                        Text("\(p.contact.name) (ID \(String(p.contact.id.prefix(10))))")
                    }
                }
            }
            .fileImporter(isPresented: $files, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                do { load(try result.get()) } catch { pendingPeer = nil; session.errorText = "读取失败，请确认文件已下载" }
            }
            .onOpenURL { url in load([url]) }
            .onChange(of: phase) { _, p in if p == .active { session.reloadFiles() } }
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
