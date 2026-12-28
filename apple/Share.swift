import SwiftUI
import UIKit
import UniformTypeIdentifiers

@objc(ShareViewController)
final class ShareViewController:UIViewController {
    private let session=Session(extensionMode:true)
    private var finished=false
    override func viewDidLoad(){
        super.viewDidLoad()
        let items=(extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers=items.flatMap{$0.attachments ?? []}
        let view=ShareSheet(session:session,providers:providers){[weak self] in self?.complete()}
        let host=UIHostingController(rootView:view)
        addChild(host)
        viewIfLoaded?.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints=false
        NSLayoutConstraint.activate([host.view.leadingAnchor.constraint(equalTo:self.view.leadingAnchor),host.view.trailingAnchor.constraint(equalTo:self.view.trailingAnchor),host.view.bottomAnchor.constraint(equalTo:self.view.bottomAnchor),host.view.topAnchor.constraint(equalTo:self.view.topAnchor)])
        host.didMove(toParent:self)
        preferredContentSize=CGSize(width:430,height:550)
    }
    private func complete(){
        if finished{return}
        finished=true
        session.finish()
        extensionContext?.completeRequest(returningItems:nil)
    }
    override func viewDidDisappear(_ animated:Bool){
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed==true {complete()}
    }
}

private struct ShareSheet:View{
    @ObservedObject var session:Session
    let providers:[NSItemProvider]
    let close:()->Void
    @State private var preparing=true
    @State private var didStart=false
    @State private var delivered=false
    @AppStorage("zhidi.language") private var language="system"
    var body:some View{
        NavigationStack{
            ScrollView{
                if delivered{
                    ContentUnavailableView("文件已送达",systemImage:"checkmark.circle.fill",description:Text("接收端已确认文件完整。"))
                }else{
                    SendingView(session:session,preparing:preparing){
                        delivered=true
                        Task{try? await Task.sleep(nanoseconds:850_000_000);close()}
                    }.padding(20)
                }
            }
            .navigationTitle("直递").navigationBarTitleDisplayMode(.inline)
            .toolbar{
                ToolbarItem(placement:.topBarLeading){LanguageMenu()}
                ToolbarItem(placement:.cancellationAction){Button(delivered ? "完成":"关闭",action:close)}
            }
            .environment(\.locale, zhidiLocale(language))
            .background(Color.ice.ignoresSafeArea())
        }.tint(.brand).task{
            guard !didStart else{return}
            didStart=true
            Pickup.clean()
            await session.start()
            defer{preparing=false}
            guard !providers.isEmpty else{session.errorText="没有收到文件，请打开原始文件后分享。";return}
            for provider in providers{
                do{
                    let file=try await Pickup.fromProvider(provider)
                    if Task.isCancelled{file.discard();return}
                    session.queue.append(file)
                }catch{
                    session.errorText="有文件读取失败。未自动发送，请核对数量后再选择设备。"
                }
            }
        }
    }
}
