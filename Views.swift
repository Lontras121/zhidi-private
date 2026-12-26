import UIKit
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CoreImage

#if !SHARE_EXTENSION
import CodeScanner
#endif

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
                        CodeScannerView(codeTypes: [.qr], scanMode: .continuous, scanInterval: 3) { result in
                            if case .success(let hit) = result, hit.string.hasPrefix("zhidi:1:") {
                                code = hit.string
                                submit()
                            }
                        }.frame(height:208).clipShape(RoundedRectangle(cornerRadius:14))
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
            if !session.ready && session.errorText != nil {Button("重新连接"){Task{await session.start()}}}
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
