using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;

namespace Zhidi {
sealed class ShellLinks {
    const string Prefix = "直递 - ";
    readonly string exe, sendTo, startup;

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
        var link = (IShellLinkW)new ShellLink();
        try {
            var persist = (IPersistFile)link;
            if (exists) {
                persist.Load(file, 0);
                var target = new StringBuilder(32768);
                link.GetPath(target, target.Capacity, IntPtr.Zero, 0);
                if (!String.Equals(target.ToString(), exe, StringComparison.OrdinalIgnoreCase)) return;
                var command = new StringBuilder(1024);
                link.GetArguments(command, command.Capacity);
                string previous = command.ToString();
                if (args == null) {
                    if (previous == "--tray" || previous.StartsWith("--send ")) File.Delete(file);
                    return;
                }
                if (previous == args) return;
            }
            link.SetPath(exe);
            link.SetWorkingDirectory(Path.GetDirectoryName(exe));
            link.SetArguments(args);
            link.SetIconLocation(exe, 0);
            link.SetDescription(args == "--tray" ? "登录后在托盘中接收文件" : "用直递发送所选文件");
            persist.Save(file, true);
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

// Persist with the Unicode Windows shell API, including on non-Chinese installations.
[ComImport, Guid("00021401-0000-0000-C000-000000000046")]
class ShellLink { }

[ComImport, Guid("000214F9-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IShellLinkW {
    void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder path, int count, IntPtr data, uint flags);
    void GetIDList(out IntPtr list);
    void SetIDList(IntPtr list);
    void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder text, int count);
    void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string text);
    void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder path, int count);
    void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string path);
    void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder text, int count);
    void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string text);
    void GetHotkey(out ushort key);
    void SetHotkey(ushort key);
    void GetShowCmd(out int mode);
    void SetShowCmd(int mode);
    void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder path, int count, out int index);
    void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string path, int index);
    void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string path, uint reserved);
    void Resolve(IntPtr window, uint flags);
    void SetPath([MarshalAs(UnmanagedType.LPWStr)] string path);
}
}
