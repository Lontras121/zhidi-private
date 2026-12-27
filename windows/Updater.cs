using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Security.Cryptography;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.IO.Compression;

namespace Zhidi {
sealed class Updater {
    const string Api="https://api.github.com/repos/Lontras121/zhidi-private/releases/latest";
    readonly Version current;
    readonly Action<string> status;
    readonly Action<string> ready;
    bool running;
    public Updater(string currentVersion, Action<string> status, Action<string> ready) {
        current=new Version(currentVersion); this.status=status; this.ready=ready;
    }
    public void Check() {
        if(running) return;
        running=true;
        Task.Factory.StartNew(Work,TaskCreationOptions.LongRunning);
    }
    void Work() {
        try {
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
            var wc=new WebClient();
            wc.Headers[HttpRequestHeader.UserAgent]="Zhidi/"+current;
            var release=new JavaScriptSerializer().Deserialize<Dictionary<string,object>>(wc.DownloadString(Api));
            var tag=Convert.ToString(release["tag_name"]).TrimStart('v');
            Version version;
            if(!Version.TryParse(tag,out version) || version<=current) return;
            var assets=(ArrayList)release["assets"];
            string zipUrl=null, sumUrl=null;
            foreach(Dictionary<string,object> asset in assets) {
                var name=Convert.ToString(asset["name"]);
                if(name=="Zhidi-Windows-x64.zip") zipUrl=Convert.ToString(asset["browser_download_url"]);
                if(name=="SHA256SUMS.txt") sumUrl=Convert.ToString(asset["browser_download_url"]);
            }
            if(String.IsNullOrEmpty(zipUrl)||String.IsNullOrEmpty(sumUrl)) throw new InvalidDataException("Release 文件不完整");
            status("发现直递 "+version+"，正在下载更新");
            var temp=Path.Combine(Path.GetTempPath(),"Zhidi-update-"+tag+"-"+Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(temp);
            var zip=Path.Combine(temp,"Zhidi-Windows-x64.zip");
            var sums=Path.Combine(temp,"SHA256SUMS.txt");
            wc.DownloadFile(zipUrl,zip); wc.DownloadFile(sumUrl,sums);
            var expected=HashFromSums(File.ReadAllText(sums));
            if(String.IsNullOrEmpty(expected) || !String.Equals(expected,Hash(zip),StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("更新包校验失败");
            var stage=Path.Combine(temp,"stage");
            ZipFile.ExtractToDirectory(zip,stage);
            if(!Directory.Exists(Path.Combine(stage,"直递"))) throw new InvalidDataException("更新包目录无效");
            ready(stage);
        } catch(Exception ex) { status("自动更新失败："+ex.Message); }
        finally { running=false; }
    }
    static string HashFromSums(string text) {
        foreach(var line in text.Split(new[]{'\r','\n'},StringSplitOptions.RemoveEmptyEntries)) {
            var parts=line.Trim().Split((char[])null,StringSplitOptions.RemoveEmptyEntries);
            if(parts.Length>=2 && parts[1].TrimStart('*')=="Zhidi-Windows-x64.zip") return parts[0];
        }
        return null;
    }
    static string Hash(string file) {
        using(var sha=SHA256.Create()) using(var stream=File.OpenRead(file))
            return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-","").ToLowerInvariant();
    }
}
}
