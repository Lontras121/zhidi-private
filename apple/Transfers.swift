import Foundation
import CryptoKit
import IrohLib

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
    static let inboxKey = "receiving-folder"
    static func choose(_ dir: URL?) throws {
        guard let dir else { UserDefaults.standard.removeObject(forKey: inboxKey); return }
        guard dir.startAccessingSecurityScopedResource() else { throw Problem("请选一个允许保存的文件夹") }
        defer { dir.stopAccessingSecurityScopedResource() }
        let data = try dir.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: inboxKey)
    }

    static func selected() throws -> URL? {
        guard let bookmark = UserDefaults.standard.data(forKey: inboxKey) else { return nil }
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale { try choose(url) }
        return url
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
        var done: UInt64 = 0, hash = SHA256(), last = Date.distantPast
        let started = Date()
        while done < n {
            try Task.checkCancellation()
            guard let b = try fd.read(upToCount: Int(min(n - done, 262144))), !b.isEmpty else { throw Problem("文件已变化，请重新选择") }
            hash.update(data: b)
            if done + UInt64(b.count) > offset {
                let skip = offset > done ? Int(offset - done) : 0
                try await ch.write(Data(b.dropFirst(skip)))
            }
            done += UInt64(b.count)
            if Date().timeIntervalSince(last) > 0.25 {
                let elapsed = max(0.05, Date().timeIntervalSince(started))
                let sent = done > offset ? Double(done - offset) : 0
                let rate = ByteCountFormatter.string(fromByteCount: Int64(sent / elapsed), countStyle: .file) + "/s"
                update(ch.route + " · " + rate + " · " + file.name, Double(done) / Double(max(1, n)))
                last = Date()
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
        let selected = try Storage.selected()
        let folder = try selected ?? Storage.destination()
        if let selected, !selected.startAccessingSecurityScopedResource() {
            throw Problem("请重新选择接收文件夹")
        }
        defer { selected?.stopAccessingSecurityScopedResource() }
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
        let rxStart = Date()
        while done < n {
            let data = try await ch.read(Int(min(n - done, 262144)))
            try fd.write(contentsOf: data)
            hash.update(data: data); done += Int64(data.count)
            if Date().timeIntervalSince(last) > 0.25 {
                let elapsed = max(0.05, Date().timeIntervalSince(rxStart))
                let got = max(0, done - offset)
                let rate = ByteCountFormatter.string(fromByteCount: Int64(Double(got) / elapsed), countStyle: .file) + "/s"
                update(ch.route + " · " + rate + " · " + name, Double(done) / Double(max(1, n)))
                last = Date()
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
