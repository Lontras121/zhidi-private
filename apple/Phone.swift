import SwiftUI
import UIKit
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

struct Dashboard: View {
    @ObservedObject var session: Session
    @State private var files = false
    @State private var choosingFolder = false
    @State private var showAccount = false
    @State private var showFriendPair = false
    @State private var selected: [PhotosPickerItem] = []
    @State private var preparing = false
    @AppStorage("zhidi.language") private var language = "system"
    @Environment(\.scenePhase) var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if session.queue.isEmpty {
                        Text("可以直接从微信、照片或文件的分享菜单选择「直递」。").font(.callout).foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            Button { files = true } label: {
                                Label("文件", systemImage: "folder").frame(maxWidth: .infinity).padding(10)
                            }.buttonStyle(.borderedProminent)
                            PhotosPicker(selection: $selected, maxSelectionCount: 100, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                                Label("照片和视频", systemImage: "photo").frame(maxWidth: .infinity).padding(10)
                            }.buttonStyle(.bordered)
                        }.disabled(preparing || session.busy)
                    }
                    SendingView(session: session, preparing: preparing)
                    Divider()
                    HStack {
                        Text("收件箱").font(.title3.bold())
                        Spacer()
                        Menu {
                            Button("选择文件夹") { choosingFolder = true }
                            Button("恢复直递默认目录") { session.setInbox(nil) }
                        } label: { Label(session.inboxName, systemImage: "folder") }
                        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
                            if case .success(let url) = result { session.setInbox(url) }
                        }
                    }
                    Text("保持直递在前台以接收。点右侧文件夹可选择「下载」。更改后，在「文件」里查看新收件。").font(.footnote).foregroundStyle(.secondary)
                    ForEach(session.received.prefix(50), id: \.self) { url in
                        ShareLink(item: url) {
                            HStack {
                                Image(systemName: "doc").foregroundStyle(Color.brand)
                                Text(url.lastPathComponent).lineLimit(2).truncationMode(.middle)
                                Spacer()
                                Image(systemName: "square.and.arrow.up")
                            }
                            .padding(12)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }.frame(maxWidth: 620).padding(20)
            }
            .background(Color.ice.ignoresSafeArea())
            .navigationTitle("直递")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        session.errorText = nil
                        showAccount = true
                    } label: {
                        Label(session.account?.name ?? "我的账号", systemImage: "person.circle")
                    }.disabled(!session.ready)
                }
                ToolbarItem(placement: .topBarTrailing) { LanguageMenu() }
            }
            .environment(\.locale, zhidiLocale(language))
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
                do { load(try result.get()) } catch { session.errorText = "读取失败，请确认文件已下载" }
            }
            .onOpenURL { url in load([url]) }
            .onChange(of: phase) { _, p in if p == .active { session.reloadFiles() } }
            .onChange(of: selected) { _, items in
                if items.isEmpty { return }
                preparing = true
                Task {
                    defer { preparing = false; selected = [] }
                    for item in items {
                        do { if let f = try await item.loadTransferable(type: MediaFile.self) { session.queue.append(f.file) } }
                        catch { session.errorText = "部分媒体未能读取，请确认原件在本机。" }
                    }
                }
            }
        }
    }

    func load(_ urls: [URL]) {
        preparing = true
        Task {
            defer { preparing = false }
            for url in urls {
                do {
                    let result = try await Task.detached { try Pickup.stage(url) }.value
                    session.queue.append(result)
                } catch { session.errorText = "无法读取这个文件，请等文件下载完成再重试。" }
            }
        }
    }
}
