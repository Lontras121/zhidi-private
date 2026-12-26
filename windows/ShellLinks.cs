using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;

namespace Zhidi {
sealed class ShellLinks {
    const string Prefix = "直递 - ";
    readonly string exe, sendTo, startup;
    readonly dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));

    public ShellLinks(string exe, string sendTo, string startup) {
        this.exe = Path.GetFullPath(exe);
        this.sendTo = sendTo;
        this.startup = Path.Combine(startup, "直递.lnk");
    }
    public bool OnLogin { get { return File.Exists(startup); } }
    public void SetLogin(bool enabled) { SetLink(startup, enabled ? "--tray" : null); }

    void SetLink(string file, string args) {
        bool exists = File.Exists(file);
        if (!exists && args == null) return;
        dynamic link = shell.CreateShortcut(file);
        try {
            if (exists && !String.Equals((string)link.TargetPath, exe, StringComparison.OrdinalIgnoreCase)) return;
            if (args == null) {
                if (link.Arguments == "--tray" || ((string)link.Arguments).StartsWith("--send "))
                    File.Delete(file);
                return;
            }
            if (exists && link.Arguments == args) return;
            link.TargetPath = exe;
            link.WorkingDirectory = Path.GetDirectoryName(exe);
            link.Arguments = args;
            link.IconLocation = exe + ",0";
            link.Description = args == "--tray" ? "登录后在托盘中接收文件" : "用直递发送所选文件";
            link.Save();
        } finally {
            Marshal.FinalReleaseComObject(link);
        }
    }

    public void Sync(IDictionary<string, string> peers) {
        var names = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        names.Add("选择设备", "--pick");
        foreach (var item in peers) {
            string name = new string(item.Value.Where(c => !Path.GetInvalidFileNameChars().Contains(c)).ToArray());
            name = name.Trim().TrimEnd('.');
            if (name.Length == 0) name = "我的设备";
            if (names.ContainsKey(name)) name += " (" + item.Key.Substring(0, 6) + ")";
            names[name] = "--send " + item.Key;
        }
        foreach (var pair in names)
            SetLink(Path.Combine(sendTo, Prefix + pair.Key + ".lnk"), pair.Value);
        foreach (var file in Directory.GetFiles(sendTo, Prefix + "*.lnk")) {
            var name = Path.GetFileNameWithoutExtension(file).Substring(Prefix.Length);
            if (!names.ContainsKey(name)) SetLink(file, null);
        }
    }
}
}
