import SwiftUI
import UIKit
import AVFoundation
import UniformTypeIdentifiers
import PhotosUI
import CoreTransferable

@main
struct ZhidiApp:App {
    @StateObject private var session=Session()
    var body:some Scene {
        WindowGroup{
            Dashboard(session:session).tint(.pine)
                .task{Pickup.clean();await session.start()}
        }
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
    @State private var selected:[PhotosPickerItem]=[]
    @State private var preparing=false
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
                    Text("收件箱").font(.title3.bold())
                    Text("保持直递在前台以接收。收到的原文件也保存在「文件」的直递目录中。").font(.footnote).foregroundStyle(.secondary)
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

struct Scanner:UIViewControllerRepresentable{
    let scan:(String)->Void
    func makeUIViewController(context:Context)->Camera{Camera(scan:scan)}
    func updateUIViewController(_ uiViewController:Camera,context:Context){}
    static func dismantleUIViewController(_ controller:Camera,coordinator:()){controller.stop()}
}
final class Camera:UIViewController,AVCaptureMetadataOutputObjectsDelegate{
    let capture=AVCaptureSession()
    var preview:AVCaptureVideoPreviewLayer?
    var previous=""
    var scanned:Date = .distantPast
    let scan:(String)->Void
    let work=DispatchQueue(label:"zhidi.camera")
    init(scan:@escaping(String)->Void){self.scan=scan;super.init(nibName:nil,bundle:nil)}
    required init?(coder:NSCoder){return nil}
    override func viewDidLoad(){
        super.viewDidLoad()
        let note=UILabel();note.text="请允许相机权限，或从照片识别配对码";note.textAlignment = .center;note.font = .preferredFont(forTextStyle:.footnote);note.frame=view.bounds;note.autoresizingMask=[.flexibleWidth,.flexibleHeight];view.addSubview(note)
        Task{
            guard await AVCaptureDevice.requestAccess(for:.video),let device=AVCaptureDevice.default(for:.video),let input=try? AVCaptureDeviceInput(device:device) else{return}
            let output=AVCaptureMetadataOutput()
            guard capture.canAddInput(input) else{return}
            capture.addInput(input)
            guard capture.canAddOutput(output) else{return}
            capture.addOutput(output);output.setMetadataObjectsDelegate(self,queue:.main)
            guard output.availableMetadataObjectTypes.contains(.qr) else{return}
            output.metadataObjectTypes=[.qr]
            let p=AVCaptureVideoPreviewLayer(session:capture);preview=p;p.videoGravity = .resizeAspectFill;p.frame=view.bounds;view.layer.addSublayer(p)
            let session=capture
            work.async{session.startRunning()}
        }
    }
    func stop(){let session=capture;work.async{session.stopRunning()}}
    override func viewDidLayoutSubviews(){super.viewDidLayoutSubviews();preview?.frame=view.bounds}
    func metadataOutput(_ output:AVCaptureMetadataOutput,didOutput metadataObjects:[AVMetadataObject],from connection:AVCaptureConnection){
        if let value=(metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue,value.hasPrefix("zhidi:1:"),value != previous || Date().timeIntervalSince(scanned)>10{
            previous=value;scanned=Date();scan(value)
        }
    }
}

