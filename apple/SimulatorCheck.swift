#if targetEnvironment(simulator)
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import CryptoKit
import IrohLib

@MainActor
enum SimulatorCheck {
    static func report(_ s:String){
        guard let folder=try? Storage.destination() else{return}
        try? Data(s.utf8).write(to:folder.appendingPathComponent("check-result.txt"),options:.atomic)
    }
    static func run(_ session:Session) async {
        do{
            guard session.ready else{throw Problem(session.errorText ?? "session failed")}
            report("starting")
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let src=folder.appendingPathComponent("课程讲义 中文 01.pdf")
            let pdf=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:320,height:250)).pdfData{ctx in
                ctx.beginPage()
                ("直递 · 文档互传" as NSString).draw(at:CGPoint(x:22,y:43),withAttributes:[.font:UIFont.systemFont(ofSize:20)])
            }
            try pdf.write(to:src)
            let provider=NSItemProvider()
            provider.suggestedName=src.lastPathComponent
            provider.registerFileRepresentation(forTypeIdentifier:UTType.pdf.identifier,fileOptions:[],visibility:.all){handler in
                handler(src,false,nil)
                return nil
            }
            let file=try await Pickup.fromProvider(provider)
            try FileManager.default.removeItem(at:src)
            guard try Data(contentsOf:file.url)==pdf,file.name=="课程讲义 中文 01.pdf" else{throw Problem("temporary URL expired")}
            let share=ShareViewController()
            share.loadViewIfNeeded()
            guard !share.children.isEmpty else{throw Problem("no sharing UI")}
            report("document provider ok")
            let key=Data((0..<32).map { UInt8($0) })
            guard key.mac("in/sample").hex=="8febb9ea1388f5cda421db1a9348f4c0eed510206e37b5ee242475554d00bb0b" else{throw Problem("MAC mismatch")}
            let box=try AES.GCM.SealedBox(combined:Data(base64Encoded:"AAECAwQFBgcICQoLEGu4f6qSsTtvxwWr2LkQAu2zmkJHERLK27fgjsd1Gps1RQ==")!)
            let decoded=try AES.GCM.open(box,using:SymmetricKey(data:key),authenticating:Data("wire".utf8))
            guard decoded==Data("Windows → iPhone".utf8) else{throw Problem("AES mismatch")}
            let a=try await Endpoint.bind(options:EndpointOptions(preset:presetMinimal(),alpns:[Channel.alpn],relayMode:RelayMode.disabled()))
            let b=try await Endpoint.bind(options:EndpointOptions(preset:presetMinimal(),alpns:[Channel.alpn],relayMode:RelayMode.disabled()))
            defer{Task{try? await a.close();try? await b.close()}}
            var remote=Device(id:b.id().description,name:"模拟接收端",ips:b.addr().directAddresses(),relay:"")
            for address in b.boundSockets(){
                if address.hasPrefix("0.0.0.0:"){remote.ips.append(address.replacingOccurrences(of:"0.0.0.0:",with:"127.0.0.1:"))}
            }
            let source=Device(id:a.id().description,name:"模拟发送端",ips:[],relay:"")
            report("crypto ok")
            let accept=Task<URL,Error>{
                guard let inc=await b.acceptNext() else{throw Problem("accept failed")}
                let conn=try await inc.accept().connect()
                let ch=Channel(conn,try await conn.acceptBi())
                let metadata=try await ch.message()
                return try await Transfer.receive(ch,peer:source,header:metadata,update:{_,_ in})
            }
            try await Transfer.send(file,peer:remote,ep:a,update:{_,_ in})
            let got=try await accept.value
            guard try Data(contentsOf:got)==pdf else{throw Problem("contents differ")}
            file.discard()
            report("PASS: document-provider + temporary-file lifetime + share host + AES-GCM and HMAC interoperability + QUIC + Chinese PDF + SHA-256")
        }catch {report("FAIL: "+String(describing:error))}
    }
}
#endif
