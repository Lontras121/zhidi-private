using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows;

namespace Zhidi {
static class Handoff {
    static readonly SecurityIdentifier User = WindowsIdentity.GetCurrent().User;
    public static readonly string Name = AppDomain.CurrentDomain.FriendlyName + "." + User.Value + "." + System.Diagnostics.Process.GetCurrentProcess().SessionId;

    public static void Forward(string[] args) {
        if (args.Length == 1 && args[0] == "--tray") return;
        try {
            using (var pipe = new NamedPipeClientStream(".", Name, PipeDirection.Out, PipeOptions.None,
                                                         TokenImpersonationLevel.Identification)) {
                pipe.Connect(4500);
                new BinaryWriter(pipe).Write(new JavaScriptSerializer().Serialize(args));
            }
        } catch (IOException) { Unavailable(); }
          catch (TimeoutException) { Unavailable(); }
          catch (UnauthorizedAccessException) { Unavailable(); }
    }

    static void Unavailable() {
        MessageBox.Show("直递暂时没有响应。请从托盘打开，稍后再试。", "直递");
    }

    public static void Listen(Action<string[]> accept) {
        var acl = new PipeSecurity();
        acl.SetAccessRuleProtection(true, false);
        acl.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.NetworkSid, null),
                                             PipeAccessRights.FullControl, AccessControlType.Deny));
        acl.AddAccessRule(new PipeAccessRule(User, PipeAccessRights.FullControl, AccessControlType.Allow));
        ThreadPool.QueueUserWorkItem(delegate {
            var json = new JavaScriptSerializer { MaxJsonLength = 196608 };
            while (true) {
                try {
                    using (var pipe = new NamedPipeServerStream(Name, PipeDirection.In, 1,
                               PipeTransmissionMode.Byte, PipeOptions.None, 8192, 0, acl)) {
                        pipe.WaitForConnection();
                        var data = new BinaryReader(pipe).ReadString();
                        var args = json.Deserialize<string[]>(data);
                        if (args != null && args.All(s => s != null)) accept(args);
                    }
                } catch (IOException) { Thread.Sleep(50); }
                  catch (ArgumentException) { }
                  catch (UnauthorizedAccessException) { return; }
                  catch (InvalidOperationException) { return; }
            }
        });
    }
}

public partial class MainWindow {
    readonly Queue<string[]> pending = new Queue<string[]>();
    readonly Dictionary<string, string> peerNames = new Dictionary<string, string>();
    ShellLinks links;
    List<string> draft;

    void EnableShell() {
        links = new ShellLinks(System.Reflection.Assembly.GetExecutingAssembly().Location,
                               Environment.GetFolderPath(Environment.SpecialFolder.SendTo),
                               Environment.GetFolderPath(Environment.SpecialFolder.Startup));
        var startup = new System.Windows.Forms.ToolStripMenuItem(L.T("登录时启动", "Start at login")) { Checked = links.OnLogin };
        startup.Click += (s, e) => {
            try { links.SetLogin(!links.OnLogin); }
            catch (Exception) { MessageBox.Show(L.T("无法更改当前账户的启动项。", "Could not update startup setting."), L.T("直递", "Zhidi")); }
            startup.Checked = links.OnLogin;
        };
        trayStartup = startup;
        tray.ContextMenuStrip.Items.Insert(2, startup);
        EnableQuickSend();
        StartUpdateCheck();
        Handoff.Listen(args => Dispatcher.BeginInvoke(new Action(() => Accept(args))));
    }

    void Accept(string[] args) {
        if (args.Length == 1 && args[0] == "--tray") return;
        if (args.Length == 0) { Restore(); return; }
        if (args[0] != "--send") Restore();
        pending.Enqueue(args);
        ProcessNext();
    }

    void ProcessNext() {
        while (ready && !busy && pending.Count > 0) {
            string[] args = pending.Dequeue();
            bool direct = args[0] == "--send";
            int offset = direct ? 2 : args[0] == "--pick" ? 1 : 0;
            var files = args.Skip(offset).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
            if (files.Count == 0 || !files.All(File.Exists)) {
                Restore();
                message.Text = "请选择存在的文件，文件夹可先打包。";
                continue;
            }
            string name;
            if (direct && peerNames.TryGetValue(args[1], out name)) {
                draft = paths;
                Select(files);
                SendTo(args[1], name);
                continue;
            }
            Restore();
            Select(paths.Concat(files));
            message.Text = direct ? "原设备已取消配对，请重新选择。" : "点击左侧设备发送";
        }
    }

    void EndSend(bool failed) {
        busy = false;
        if (draft != null) {
            if (failed) {
                Restore();
                if (draft.Count != 0) pending.Enqueue(new[] { "--pick" }.Concat(draft).ToArray());
            } else {
                paths = draft;
            }
            draft = null;
        }
        RefreshSelection();
        if (!busy && pendingUpdateStage!=null) { var stage=pendingUpdateStage; pendingUpdateStage=null; ApplyUpdate(stage); return; }
        ProcessNext();
    }
}
}
