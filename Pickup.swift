import Foundation
import UniformTypeIdentifiers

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
        // Keep each file URL inside the provider callback. Some apps only vend public.data.
        let files = provider.registeredTypeIdentifiers.filter {
            $0 != UTType.fileURL.identifier && $0 != UTType.url.identifier && $0 != UTType.data.identifier
        }
        let types = files + [UTType.data.identifier]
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
