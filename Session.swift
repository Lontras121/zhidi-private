import Foundation
import SwiftUI
import UIKit
import IrohLib
import CryptoKit

@MainActor
final class Session:ObservableObject {
    @Published var peers:[Device]=[]
    @Published var queue:[Entry]=[]
    @Published var status="正在启动"
    @Published var progress:Double=0
    @Published var busy=false
    @Published var ready=false
    @Published var received:[URL]=[]
    @Published var inboxName = "直递"
    func setInbox(_ url:URL?) {
        do {
            try Storage.choose(url)
            inboxName = url?.lastPathComponent ?? "直递"
            errorText = nil
            reloadFiles()
        } catch { errorText = "无法保存到这个位置，请选择本机的下载文件夹。" }
    }
    @Published var errorText:String?
    private var profile:Profile?
    private var ep:Endpoint?
    private var job:Task<Void,Never>?
    private var loop:Task<Void,Never>?
    private var watchers=[String:Task<Void,Never>]()
    private var inflight=Set<String>()
    let extensionMode:Bool
    init(extensionMode:Bool=false){self.extensionMode=extensionMode}
    func start() async {
        if ready{return}
        do {
            let p:Profile
            if let saved=try Vault.read(){p=saved}
            else{
                let model=UIDevice.current.userInterfaceIdiom == .pad ? "iPad":"iPhone"
                p=Profile(identity:SecretKey.generate().toBytes(),name:model+(extensionMode ? " 分享":""),peers:[])
                try Vault.write(p)
            }
            profile=p;peers=p.peers
            let ep=try await Endpoint.bind(options:EndpointOptions(preset:presetN0(),secretKey:p.identity,alpns:[Channel.alpn]))
            self.ep=ep;ready=true;errorText=nil;status="选择设备即可发送"
            if !extensionMode {
                reloadFiles();listen()
                loop=Task{[weak self] in
                    while !Task.isCancelled,let inc=await ep.acceptNext() {
                        Task { [weak self] in
                            do{
                                let c=try await inc.accept().connect()
                                guard let peer=self?.peers.first(where:{$0.id==c.remoteId().description}) else{try? c.close(errorCode:1,reason:Data());return}
                                let channel=Channel(c,try await timed(20){try await c.acceptBi()})
                                await self?.incoming(channel,peer)
                            }catch{}
                        }
                    }
                }
            }
        }catch{
            #if targetEnvironment(simulator)
            errorText=String(describing:error)
            #else
            errorText="设备初始化失败。请解锁设备并允许直递使用本地网络。"
            #endif
            status="未连接"
        }
    }
    func listen(){
        guard !extensionMode,let ep else{return}
        for peer in peers where watchers[peer.id]==nil {
            guard let key=peer.key else{continue}
            watchers[peer.id]=Task{[weak self] in
                while !Task.isCancelled {
                    do{
                        let pipe=try await Bridge.receive(key:key,dest:ep.id().description)
                        try Task.checkCancellation()
                        if self?.peers.first(where:{$0.id==peer.id})?.key==key {
                            await self?.incoming(Channel(pipe),peer)
                        }
                    }catch{
                        if Task.isCancelled{return}
                        try? await Task.sleep(nanoseconds:4_000_000_000)
                    }
                }
            }
        }
    }
    func reloadFiles(){
        if UserDefaults.standard.data(forKey:Storage.inboxKey) != nil {
            inboxName = (try? Storage.selected())?.lastPathComponent ?? "请重新选择"
            received = []
            return
        }
        if let d=try? Storage.destination(),let fs=try? Storage.manager.contentsOfDirectory(at:d,includingPropertiesForKeys:[.contentModificationDateKey],options:.skipsHiddenFiles){
            received=fs.filter{!$0.hasDirectoryPath}.sorted{
                ((try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >
                ((try? $1.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }
        }
    }
    func incoming(_ ch:Channel,_ peer:Device) async {
        defer{ch.close()}
        do{
            let header=try await ch.message()
            let id=peer.id+":"+(header["name"] as? String ?? "")
            guard inflight.insert(id).inserted else{throw Problem("正在接收同名文件")}
            defer{inflight.remove(id)}
            let path=try await Transfer.receive(ch,peer:peer,header:header,update:meter())
            reloadFiles();status="已校验并保存 · "+path.lastPathComponent;progress=1
        }catch{
            try? await ch.packet(["error":error.localizedDescription])
            try? await ch.finish()
            fail(error)
        }
    }
    func meter() -> Meter {
        return {[weak self] name,fraction in Task{@MainActor in self?.status=name;self?.progress=fraction}}
    }
    func finish(){
        job?.cancel();loop?.cancel()
        for task in watchers.values{task.cancel()}
        if let ep{Task{try? await ep.close()}}
        for file in queue{file.discard()}
    }
    func forget(_ device:Device){
        guard var p=profile else{return}
        p.peers.removeAll{$0.id==device.id}
        do{try Vault.write(p);profile=p;peers=p.peers;watchers.removeValue(forKey:device.id)?.cancel()}catch{fail(error)}
    }
    func fail(_ error:Error){
        errorText=(error as? Problem)?.text ?? "传输未完成。请确认两台设备都已打开直递并允许联网，再试一次。"
        status="需要重试";busy=false
    }
    func pair(_ raw:String) async{
        guard let ep,var p=profile,!busy else{return}
        busy=true;status="正在配对";errorText=nil
        defer{busy=false}
        do{
            let code=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard code.hasPrefix("zhidi:1:"),code.count<=4096,
                  let data=Data(base64url:String(code.dropFirst(8))),
                  let q=try JSONSerialization.jsonObject(with:data) as? [String:Any],
                  let token=q["token"] as? String,let key=Data(base64url:token),key.count==32 else{throw Problem("请使用电脑上的直递配对码")}
            var device=try Device(q);device.key=key
            let link=try await Channel.connect(ep,device)
            defer{link.close()}
            let me=Device(id:ep.id().description,name:p.name,ips:ep.addr().directAddresses().filter(Device.local),relay:ep.addr().relayUrl() ?? "")
            try await link.packet(["op":"pair","token":token,"peer":me.publicInfo])
            try await link.finish()
            let msg=try await link.message()
            guard let rawPeer=msg["peer"] as? [String:Any] else{throw Problem("请刷新配对码")}
            var pc=try Device(rawPeer)
            guard pc.id==device.id else{throw Problem("设备不匹配")}
            pc.key=key.mac("bind/"+me.id+"/"+pc.id)
            p.peers.removeAll{$0.id==pc.id};p.peers.append(pc)
            try Vault.write(p);profile=p;peers=p.peers
            watchers.removeValue(forKey:pc.id)?.cancel()
            listen();status="已配对 · "+pc.name
        }catch{fail(error)}
    }
    func cancel(){job?.cancel();status="正在取消"}
    func send(to peer:Device,finished:@escaping ()->Void={}){
        guard !queue.isEmpty,let ep,!busy else{return}
        busy=true;progress=0;errorText=nil;status="正在连接 · "+peer.name
        job=Task{
            do{
                while let file=queue.first{
                    try Task.checkCancellation()
                    try await Transfer.send(file,peer:peer,ep:ep,update:meter())
                    if queue.first?.id==file.id{queue.removeFirst()}
                    file.discard()
                }
                progress=1;status="已送达 · "+peer.name;busy=false;finished()
            }catch is CancellationError{status="已取消";busy=false}
            catch{fail(error)}
        }
    }
}
