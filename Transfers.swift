import Foundation
import UIKit
import Security
import CryptoKit
import IrohLib
import SwiftUI

struct Profile:Codable {
    var identity:Data
    var name:String
    var peers:[Device]
}
enum Vault {
    static func query(shared:Bool) -> [String:Any] {
        var q:[String:Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"com.zhidi.device.v1",kSecAttrAccount as String:"local"]
        if shared, let group=Bundle.main.object(forInfoDictionaryKey:"SharedAccessGroup") as? String,!group.contains("$") {
            q[kSecAttrAccessGroup as String]=group
        }
        return q
    }
    static func read() throws -> Profile? {
        for shared in [true,false] {
            var q=query(shared:shared)
            q[kSecReturnData as String]=true
            var result:CFTypeRef?
            let s=SecItemCopyMatching(q as CFDictionary,&result)
            if s==errSecSuccess,let bytes=result as? Data {return try JSONDecoder().decode(Profile.self,from:bytes)}
            if s != errSecItemNotFound && s != errSecMissingEntitlement{throw Problem("请解锁设备后再试")}
        }
        return nil
    }
    static func write(_ p:Profile) throws{
        let bytes=try JSONEncoder().encode(p)
        for shared in [true,false]{
            var q=query(shared:shared)
            var status=SecItemUpdate(q as CFDictionary,[kSecValueData as String:bytes] as CFDictionary)
            if status==errSecItemNotFound{
                q[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                q[kSecValueData as String]=bytes
                status=SecItemAdd(q as CFDictionary,nil)
            }
            if status==errSecSuccess{return}
            if status != errSecMissingEntitlement{break}
        }
        throw Problem("无法保存设备配对，请确认签名和钥匙串权限")
    }
}
struct Entry:Identifiable {
    var id=UUID()
    var url:URL
    var name:String
    var temp:Bool
    var size:Int64 { (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize).map(Int64.init) ?? 0 }
    func discard(){if temp && url.deletingLastPathComponent().lastPathComponent.hasPrefix("zhidi-"){try? FileManager.default.removeItem(at:url.deletingLastPathComponent())}}
}
enum Storage {
    static let manager=FileManager.default
    static func valid(_ s:String) throws -> String {
        guard !s.isEmpty,s != ".",s != "..",s.utf16.count<=220,
              !s.hasSuffix("."),!s.hasSuffix(" "),
              s.rangeOfCharacter(from:CharacterSet(charactersIn:"/\\:*?\"<>|").union(.controlCharacters))==nil else{throw Problem("文件名过长或无效")}
        return s
    }
    static func destination() throws -> URL{
        try manager.url(for:.documentDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
    }
    static func unique(_ src:URL,_ base:URL) throws -> URL {
        for i in 0..<10000{
            let stem=base.deletingPathExtension().lastPathComponent
            let ext=base.pathExtension
            let to=i==0 ? base:base.deletingLastPathComponent().appendingPathComponent(stem+" (\(i))"+(ext.isEmpty ? "":"."+ext))
            if !manager.fileExists(atPath:to.path){try manager.moveItem(at:src,to:to);return to}
        }
        throw Problem("同名文件太多")
    }
}
typealias Meter=(String,Double)->Void
enum Transfer {
    static func send(_ file:Entry,peer:Device,ep:Endpoint,update:@escaping Meter) async throws {
        let ch=try await Channel.connect(ep,peer)
        defer{ch.close()}
        let fd=try FileHandle(forReadingFrom:file.url)
        defer{try? fd.close()}
        let n=try fd.seekToEnd()
        try fd.seek(toOffset:0)
        try await ch.packet(["op":"send","name":try Storage.valid(file.name),"size":n])
        let response=try await ch.message()
        guard let offset=(response["offset"] as? NSNumber)?.uint64Value,offset<=n,
              let challenge=response["challenge"] as? String else{throw Problem("接收端未准备好")}
        var done:UInt64=0, hash=SHA256(),last=Date.distantPast
        while done<n {
            try Task.checkCancellation()
            guard let b=try fd.read(upToCount:Int(min(n-done,262144))),!b.isEmpty else{throw Problem("文件已变化，请重新选择")}
            hash.update(data:b)
            if done+UInt64(b.count)>offset{
                let skip=offset>done ? Int(offset-done):0
                try await ch.write(Data(b.dropFirst(skip)))
            }
            done+=UInt64(b.count)
            if Date().timeIntervalSince(last)>0.22{
                update(ch.route+" · "+file.name,Double(done)/Double(n))
                last=Date()
            }
        }
        let digest=Data(hash.finalize()).hex
        try await ch.packet(["sha256":digest,"challenge":challenge])
        try await ch.finish()
        update("等待校验 · "+file.name,1)
        let result=try await ch.message()
        guard result["ok"] as? Bool == true,result["sha256"] as? String == digest else{throw Problem("接收端未确认文件完整")}
    }
    static func receive(_ ch:Channel,peer:Device,header:[String:Any],update:@escaping Meter) async throws -> URL {
        let name=try Storage.valid(header["name"] as? String ?? "")
        guard header["op"] as? String=="send",let n=(header["size"] as? NSNumber)?.int64Value,n>=0,n<(1<<52) else{throw Problem("不支持的文件大小")}
        let folder=try Storage.destination()
        let partDir=try Storage.manager.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let ident=Data(SHA256.hash(data:Data((peer.id+"|"+name+"|"+String(n)).utf8))).hex
        let part=partDir.appendingPathComponent(ident+".part")
        if !Storage.manager.fileExists(atPath:part.path){
            guard Storage.manager.createFile(atPath:part.path,contents:nil) else{throw Problem("不能创建临时文件")}
        }
        let fd=try FileHandle(forUpdating:part)
        defer{try? fd.close()}
        let offset=Int64(try fd.seekToEnd())
        guard offset<=n else{throw Problem("续传长度不匹配")}
        if let free=try? folder.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity,Int64(free)<n-offset+8388608{throw Problem("本机空间不足")}
        let challenge=try Data.randomBytes(16).hex
        try await ch.packet(["offset":offset,"challenge":challenge])
        if let b=ch.conn,b.remoteId().description != peer.id{throw Problem("设备不匹配")}
        var hash=SHA256(),done:Int64=0,last=Date.distantPast
        try fd.seek(toOffset:0)
        while done<offset {
            guard let data=try fd.read(upToCount:Int(min(offset-done,262144))),!data.isEmpty else{throw Problem("续传文件不完整")}
            hash.update(data:data);done+=Int64(data.count)
        }
        while done<n {
            let data=try await ch.read(Int(min(n-done,262144)))
            try fd.write(contentsOf:data)
            hash.update(data:data);done+=Int64(data.count)
            if Date().timeIntervalSince(last)>0.22{
                update("正在接收 · "+name,Double(done)/Double(n))
                last=Date()
            }
        }
        let receipt=try await ch.message()
        let digest=Data(hash.finalize()).hex
        guard receipt["sha256"] as? String == digest,receipt["challenge"] as? String==challenge else{
            try fd.truncate(atOffset:0)
            throw Problem("校验未通过，请重新传输")
        }
        try fd.synchronize()
        try fd.close()
        let result=try Storage.unique(part,folder.appendingPathComponent(name))
        try await ch.packet(["ok":true,"sha256":digest,"name":result.lastPathComponent])
        try await ch.finish()
        await ch.waitStopped()
        return result
    }
}

@MainActor
final class Session:ObservableObject {
    @Published var peers:[Device]=[]
    @Published var queue:[Entry]=[]
    @Published var status="正在启动"
    @Published var progress:Double=0
    @Published var busy=false
    @Published var ready=false
    @Published var received:[URL]=[]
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
            self.ep=ep;ready=true;status="选择设备即可发送"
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
        }catch{fail(error)}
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

