import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PhotosUI
import CoreTransferable

@main
struct ZhidiApp:App {
    @StateObject private var session=Session()
    @AppStorage("zhidi.language") private var language="system"
    var body:some Scene {
        WindowGroup{
            Dashboard(session:session).tint(.pine)
                .environment(\.locale, zhidiLocale(language))
                .task{Pickup.clean();await session.start()}
        }
    }
}

func zhidiLocale(_ language:String)->Locale {
    Locale(identifier: language=="en" ? "en" : language=="zh" ? "zh-Hans" : Locale.current.identifier)
}

struct LanguageMenu:View {
    @AppStorage("zhidi.language") private var language="system"
    var body:some View {
        Menu {
            Button("跟随系统") { language="system" }
            Button("中文") { language="zh" }
            Button("English") { language="en" }
        } label: { Label("语言",systemImage:"globe") }
    }
}
private struct MediaFile:Transferable {
    let file:Entry
    static var transferRepresentation:some TransferRepresentation{
        FileRepresentation(importedContentType:.movie){data in MediaFile(file:try Pickup.stage(data.file))}
        FileRepresentation(importedContentType:.image){data in MediaFile(file:try Pickup.stage(data.file))}
    }
}
struct Dashboard:View {
    @ObservedObject var session:Session
    @State private var files=false
    @State private var choosingFolder=false
    @State private var selected:[PhotosPickerItem]=[]
    @State private var preparing=false
    @AppStorage("zhidi.language") private var language="system"
    @Environment(\.scenePhase) var phase
    var body:some View{
        NavigationStack{
            ScrollView{
                VStack(alignment:.leading,spacing:20){
                    if session.queue.isEmpty {
                        Text("可以直接从微信、照片或文件的分享菜单选择「直递」。").font(.callout).foregroundStyle(.secondary)
                        HStack(spacing:12){
                            Button{files=true}label:{Label("文件",systemImage:"folder").frame(maxWidth:.infinity).padding(8)}
                            PhotosPicker(selection:$selected,maxSelectionCount:100,matching:.any(of:[.images,.videos]),preferredItemEncoding:.current){Label("照片和视频",systemImage:"photo").frame(maxWidth:.infinity).padding(8)}
                        }.buttonStyle(.bordered).disabled(preparing || session.busy)
                    }
                    SendingView(session:session,preparing:preparing)
                    Divider()
                    HStack {
                        Text("收件箱").font(.title3.bold())
                        Spacer()
                        Menu {
                            Button("选择文件夹") { choosingFolder = true }
                            Button("恢复直递默认目录") { session.setInbox(nil) }
                        } label: { Label(session.inboxName,systemImage:"folder") }
                        .fileImporter(isPresented:$choosingFolder,allowedContentTypes:[.folder]) { result in
                            if case .success(let url) = result { session.setInbox(url) }
                        }
                    }
                    Text("保持直递在前台以接收。点右侧文件夹可选择「下载」。更改后，在「文件」里查看新收件。").font(.footnote).foregroundStyle(.secondary)
                    ForEach(session.received.prefix(50),id:\.self){url in
                        ShareLink(item:url){
                            HStack{
                                Image(systemName:"doc")
                                Text(url.lastPathComponent).lineLimit(2).truncationMode(.middle)
                                Spacer()
                                Image(systemName:"square.and.arrow.up")
                            }.padding(.vertical,6)
                        }
                    }
                }.frame(maxWidth:620).padding(22)
            }
            .navigationTitle("直递")
            .toolbar { ToolbarItem(placement:.topBarTrailing) { LanguageMenu() } }
            .environment(\.locale, zhidiLocale(language))
            .fileImporter(isPresented:$files,allowedContentTypes:[.item],allowsMultipleSelection:true){result in
                do{load(try result.get())}catch{session.errorText="读取失败，请确认文件已下载"}
            }
            .onOpenURL{url in load([url])}
            .onChange(of:phase){_,p in if p == .active {session.reloadFiles()}}
            .onChange(of:selected){_,items in
                if items.isEmpty{return}
                preparing=true
                Task{
                    defer{preparing=false;selected=[]}
                    for item in items{
                        do{if let f=try await item.loadTransferable(type:MediaFile.self){session.queue.append(f.file)}}
                        catch{session.errorText="部分媒体未能读取，请确认原件在本机。"}
                    }
                }
            }
        }
    }
    func load(_ urls:[URL]){
        preparing=true
        Task{
            defer{preparing=false}
            for url in urls{
                do{
                    let result=try await Task.detached{try Pickup.stage(url)}.value
                    session.queue.append(result)
                }catch{session.errorText="无法读取这个文件，请等文件下载完成再重试。"}
            }
        }
    }
}
