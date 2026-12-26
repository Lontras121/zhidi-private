import UIKit
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CoreImage

enum Pickup {
    static func temp(_ name:String) throws -> URL {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("zhidi-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        return folder.appendingPathComponent(try Storage.valid(name))
    }
    static func stage(_ original:URL, suggested:String?=nil) throws -> Entry {
        let access=original.startAccessingSecurityScopedResource()
        defer{if access{original.stopAccessingSecurityScopedResource()}}
        guard original.isFileURL,(try original.resourceValues(forKeys:[.isRegularFileKey])).isRegularFile==true else{throw Problem("没有收到本地文件。请在微信中先等文件下载完成。")}
        var name=original.lastPathComponent
        if let s=suggested,!s.isEmpty, !s.contains("/"),!s.contains("\\") {
            if s.lowercased().hasSuffix("."+original.pathExtension.lowercased()) || original.pathExtension.isEmpty {name=s}
            else if (s as NSString).pathExtension.isEmpty{name=s+"."+original.pathExtension}
        }
        let target=try temp(name)
        try FileManager.default.copyItem(at:original,to:target)
        return Entry(url:target,name:name,temp:true)
    }
    static func clean() {
        let temp=FileManager.default.temporaryDirectory
        let dirs=(try? FileManager.default.contentsOfDirectory(at:temp,includingPropertiesForKeys:[.creationDateKey])) ?? []
        for dir in dirs where dir.lastPathComponent.hasPrefix("zhidi-") {
            guard UUID(uuidString:String(dir.lastPathComponent.dropFirst(6))) != nil,let date=try? dir.resourceValues(forKeys:[.creationDateKey]).creationDate,date.timeIntervalSinceNow < -86400 else{continue}
            try? FileManager.default.removeItem(at:dir)
        }
    }
    static func fromProvider(_ provider:NSItemProvider) async throws -> Entry {
        let name=provider.suggestedName
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier){
            do{
                return try await withCheckedThrowingContinuation { (cont:CheckedContinuation<Entry,Error>) in
                    provider.loadItem(forTypeIdentifier:UTType.fileURL.identifier,options:nil){value,error in
                        do{
                            var url=value as? URL
                            if let data=value as? Data {url=URL(dataRepresentation:data,relativeTo:nil)}
                            if let text=value as? String {url=URL(string:text)}
                            guard let url,url.isFileURL else{throw Problem("文件链接不可用")}
                            cont.resume(returning:try stage(url,suggested:name))
                        }catch{cont.resume(throwing:error)}
                    }
                }
            }catch{}
        }
        var types=provider.registeredTypeIdentifiers.filter{$0 != UTType.fileURL.identifier && $0 != UTType.url.identifier}
        if provider.hasItemConformingToTypeIdentifier(UTType.data.identifier){types.append(UTType.data.identifier)}
        for type in types {
            do{
                return try await withCheckedThrowingContinuation { (cont:CheckedContinuation<Entry,Error>) in
                    provider.loadFileRepresentation(forTypeIdentifier:type){url,error in
                        do{
                            guard let url else{throw Problem("分享来源未提供文件")}
                            // NSItemProvider may remove its URL immediately after this callback returns.
                            cont.resume(returning:try stage(url,suggested:name))
                        }catch{cont.resume(throwing:error)}
                    }
                }
            }catch{}
        }
        throw Problem("微信或分享来源没有交付可读取的文件。请等下载完成后再试。")
    }
}

extension Color {
    static let pine=Color(red:0.055,green:0.387,blue:0.331)
    static let mist=Color(red:0.88,green:0.95,blue:0.91)
}
struct PairPanel:View {
    @ObservedObject var session:Session
    @State private var code=""
    @State private var image:PhotosPickerItem?
    @Environment(\.dismiss) var dismiss
    let camera:Bool
    var body:some View{
        NavigationStack {
            Form{
                Section{
                    if camera {
                        #if !SHARE_EXTENSION
                        Scanner{ value in code=value;submit() }.frame(height:208).clipShape(RoundedRectangle(cornerRadius:14))
                        #endif
                    }
                    PhotosPicker(selection:$image,matching:.images){
                        Label("从照片识别电脑上的配对码",systemImage:"qrcode.viewfinder")
                    }.onChange(of:image){_,item in
                        Task{
                            guard let data=try? await item?.loadTransferable(type:Data.self),let img=CIImage(data:data),
                                  let reader=CIDetector(ofType:CIDetectorTypeQRCode,context:nil,options:[CIDetectorAccuracy:CIDetectorAccuracyHigh]),
                                  let result=reader.features(in:img).compactMap({($0 as? CIQRCodeFeature)?.messageString}).first else{session.errorText="图片中没有有效的二维码";return}
                            code=result;submit()
                        }
                    }
                    TextField("或粘贴直递配对码",text:$code).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("确认配对",action:submit).disabled(code.isEmpty || session.busy || !session.ready)
                }header:{ Text("电脑端打开直递，点「添加设备」") }
                footer:{Text("只与自己的设备配对。设备都在线时可以随时互发。")}
                if session.busy {ProgressView("正在连接…")}
                if let error=session.errorText{Text(error).foregroundStyle(.red)}
            }
            .navigationTitle("添加电脑").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("返回"){dismiss()}}}
        }.tint(.pine)
    }
    func submit(){
        guard !session.busy,session.ready else{return}
        Task{await session.pair(code);if session.errorText==nil{dismiss()}}
    }
}

struct SendingView:View {
    @ObservedObject var session:Session
    @State private var showPair=false
    var preparing=false
    var finished:()->Void = {}
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            if let file=session.queue.first{
                HStack(spacing:13){
                    Image(systemName:"doc.fill").font(.title2).foregroundStyle(Color.pine)
                    VStack(alignment:.leading,spacing:5){
                        Text(file.name).font(.headline).lineLimit(2).truncationMode(.middle)
                        Text("\(session.queue.count) 个文件 · "+ByteCountFormatter.string(fromByteCount:session.queue.reduce(Int64(0)){$0+$1.size},countStyle:.file)).font(.footnote)
                    }
                    Spacer()
                    if !session.extensionMode && !session.busy{
                        Button{session.queue.forEach{$0.discard()};session.queue=[]}label:{Image(systemName:"xmark.circle.fill")}.accessibilityLabel("清空")
                    }
                }.foregroundStyle(.black.opacity(0.78)).padding().background(Color.mist,in:RoundedRectangle(cornerRadius:16))
            }
            if preparing{ProgressView("正在读取分享的文件…")}
            if session.busy || session.progress>0 {ProgressView(value:session.progress).tint(.pine)}
            if let e=session.errorText{Text(e).font(.callout).foregroundStyle(.red)}
            else{Text(session.status).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)}
            if session.busy {Button("取消发送",role:.cancel){session.cancel()}}
            HStack{
                Text("我的设备").font(.title3.bold())
                Spacer()
                Button{session.errorText=nil;showPair=true}label:{Label("添加",systemImage:"plus")}.disabled(!session.ready || session.busy)
            }
            if session.peers.isEmpty {
                Text(session.extensionMode ? "首次分享请先添加电脑。若系统将主程序与分享菜单隔离，可在这里单独配对，文件会保留在本页。":"打开电脑上的直递，点击「添加设备」，用这台设备扫描二维码。").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(session.peers){peer in
                Button{
                    session.send(to:peer,finished:finished)
                }label:{
                    HStack(spacing:14){
                        Image(systemName:"desktopcomputer").font(.title2).frame(width:34)
                        VStack(alignment:.leading,spacing:3){
                            Text(peer.name).font(.headline).lineLimit(1)
                            Text(session.queue.isEmpty ? "已配对":"点按发送").font(.caption)
                        }
                        Spacer()
                        Image(systemName:"paperplane.fill").font(.title3)
                    }.padding().foregroundStyle(.white).background(Color.pine,in:RoundedRectangle(cornerRadius:15))
                }.buttonStyle(.plain).disabled(preparing || session.queue.isEmpty || !session.ready || session.busy)
                .contextMenu{Button("移除配对",role:.destructive){session.forget(peer)}}
            }
            if !session.peers.isEmpty{
                Text("优先直连。连接受限时通过公共服务加密转发，请保持发送页面打开。").font(.caption).foregroundStyle(.secondary)
            }
        }.sheet(isPresented:$showPair){PairPanel(session:session,camera:!session.extensionMode)}
    }
}

