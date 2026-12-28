using System;
using System.Threading;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Collections;
using System.Collections.Generic;
using Microsoft.Win32;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Threading;

namespace Zhidi {
public partial class MainWindow {
    static void AssertUI(bool b, string m) {
        if (!b) throw new Exception(m);
    }
    static void WaitFor(Func<bool> condition, string label) {
        var sw = Stopwatch.StartNew();
        while (!condition() && sw.Elapsed.TotalSeconds < 24) {
            Dispatcher.CurrentDispatcher.Invoke(new Action(delegate {}), DispatcherPriority.Background);
            Thread.Sleep(75);
        }
        AssertUI(condition(), label);
    }
    [STAThread]
    public static int UITest(string[] args) {
        string tmp = args[0];
        var app = new Application();
        MainWindow a = null, b = null;
        try {
            Environment.SetEnvironmentVariable("LOCALAPPDATA", Path.Combine(tmp, "a"));
            a = new MainWindow(false);
            Environment.SetEnvironmentVariable("LOCALAPPDATA", Path.Combine(tmp, "b"));
            b = new MainWindow(false);
            WaitFor(() => a.ready && b.ready, "not ready");
            a.Post(new { cmd = "folder", path = Path.Combine(tmp, "a") });
            b.Post(new { cmd = "folder", path = Path.Combine(tmp, "b") });
            var sendFolder = Directory.CreateDirectory(Path.Combine(tmp, "send")).FullName;
            b.links = new ShellLinks(System.Reflection.Assembly.GetExecutingAssembly().Location, sendFolder, tmp);
            b.links.SetLogin(true);
            AssertUI(File.Exists(Path.Combine(tmp, "直递.lnk")), "Unicode login shortcut");
            AssertUI(b.links.OnLogin, "startup link");
            b.links.SetLogin(false);
            AssertUI(!b.links.OnLogin, "remove startup link");
            a.pairing = new Window();
            a.pairing.Closed += (s, e) => { a.pairing = null; };
            a.qr = new System.Windows.Controls.Image();
            a.pairNotice = LabelText("正在准备");
            a.Post(new { cmd = "invite" });
            WaitFor(() => a.invite.Length > 50 && a.qr.Source != null, "QR");
            b.Post(new { cmd = "pair", code = a.invite });
            WaitFor(() => a.devices.Children.Count == 1 && b.devices.Children.Count == 1, "paired");
            Console.WriteLine("WPF + IPC: paired and QR rendered");
            using (var menu=Registry.CurrentUser.OpenSubKey(@"Software\Classes\*\shell\Zhidi")) {
                AssertUI(menu!=null && (string)menu.GetValue("MUIVerb")=="直递", "context menu root");
                using (var children=menu.OpenSubKey("shell")) {
                    AssertUI(children!=null && children.GetSubKeyNames().Length>=2, "context menu devices");
                }
            }
            Console.WriteLine("Explorer: cascading context menu registered");
            AssertUI(b.QuickTarget()==b.peerNames.Keys.Single(), "unique PC not selected");
            if (args.Length > 1 && args[1]=="--explorer") return b.ExplorerTest(tmp,a);
            var oneKey=Path.Combine(tmp,"单键发送示例.txt");
            File.WriteAllText(oneKey,"direct");
            b.QuickSend(new[]{oneKey});
            WaitFor(()=>!b.busy && File.Exists(Path.Combine(tmp,"a",Path.GetFileName(oneKey))),"quick send");
            AssertUI(File.ReadAllText(Path.Combine(tmp,"a",Path.GetFileName(oneKey)))=="direct","wrong file");
            b.computers.Add("another");
            AssertUI(b.QuickTarget()==null,"multiple computers without a target");
            b.SaveQuick(new Shortcut("Ctrl + 4"),b.peerNames.Keys.Single());
            AssertUI(b.QuickTarget()==b.peerNames.Keys.Single() && b.shortcut.Label=="Ctrl + 4", "pinned");
            b.SaveQuick(new Shortcut(),"");
            b.computers.Remove("another");
            Console.WriteLine("Quick send: single PC, explicit target and multiple-PC safeguards passed");
            var path = Path.Combine(tmp, "手机发来的讲义.pdf");
            File.WriteAllText(path, "Windows document handoff · 12345678", Encoding.UTF8);
            b.Select(new[] { path });
            ((System.Windows.Controls.Button)b.devices.Children[0])
                .RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Button.ClickEvent));
            WaitFor(() => !b.busy && b.paths.Count == 0 && a.mode.Text == "校验通过", "send");
            AssertUI(File.ReadAllBytes(path).SequenceEqual(
                         File.ReadAllBytes(Path.Combine(tmp, "a", Path.GetFileName(path)))),
                     "readback");
            Console.WriteLine("WPF + IPC: direct file routing, receipt and hash verified");
            string target = b.peerNames.Keys.Single();
            string link = Directory.GetFiles(sendFolder, "*.lnk").Single(l => !l.Contains("选择设备"));
            Handoff.Listen(input => b.Dispatcher.BeginInvoke(new Action(() => b.Accept(input))));
            string first = Path.Combine(tmp, "图 片 1.jpg"), next = Path.Combine(tmp, "图 片 2.jpg");
            File.WriteAllBytes(first, new byte[500001]);
            File.WriteAllBytes(next, new byte[410009]);
            b.Select(new[] { path });
            var proc = Process.Start(new ProcessStartInfo(link, "\"" + first + "\" \"" + next + "\"") {
                UseShellExecute = true, WindowStyle = ProcessWindowStyle.Hidden
            });
            WaitFor(() => File.Exists(Path.Combine(tmp, "a", Path.GetFileName(next))) && !b.busy, "SendTo shortcut");
            AssertUI(b.paths.Count == 1 && b.paths[0] == path, "draft changed");
            foreach (var input in new[] { first, next })
                AssertUI(File.ReadAllBytes(input).SequenceEqual(File.ReadAllBytes(
                        Path.Combine(tmp, "a", Path.GetFileName(input)))), "SendTo data");
            Console.WriteLine("Explorer: shortcut, handoff, multiple files and draft passed");
            b.Post(new { cmd = "forget", id = target });
            WaitFor(() => b.peerNames.Count == 0 && !File.Exists(link), "remove device shortcut");
            AssertUI(Directory.GetFiles(sendFolder, "*.lnk").Length == 1, "generic link");
            Console.WriteLine("Explorer: login toggle and unpair cleanup passed");
            L.Set("en");
            b.ApplyLanguage();
            AssertUI(b.Title == "Zhidi" && b.accountLabel.Text == "My account", "English UI switch");
            b.Post(new { cmd = "account", name = "Tester" });
            WaitFor(() => b.accountName == "Tester" && b.accountId.Length == 64 && b.accountLabel.Text == "Tester", "account create");
            L.Set("zh");
            b.ApplyLanguage();
            AssertUI(b.Title == "直递", "Chinese UI switch");
            Console.WriteLine("UI: bilingual switch and account creation passed");
            if (Environment.GetEnvironmentVariable("ZHIDI_SCREEN_TEST") == "1") b.CheckScreens();
            return 0;
        } catch (Exception e) {
            Console.WriteLine("error " + e.Message);
            if (a != null) Console.WriteLine(a.message.Text);
            if (b != null) Console.WriteLine(b.message.Text);
            return 1;
        } finally {
            if (a != null) {
                a.quitting = true;
                a.Stop();
            }
            if (b != null) {
                b.quitting = true;
                b.Stop();
            }
            try {
                Registry.CurrentUser.DeleteSubKeyTree(@"Software\Classes\*\shell\Zhidi", false);
                Registry.CurrentUser.DeleteSubKeyTree(@"Software\Classes\Directory\shell\Zhidi", false);
            } catch (Exception) { }
            app.Shutdown();
        }
    }
}
class CheckEntry {
    [STAThread]
    public static int Main(string[] args) {
        if (args.Length > 1 && args[0] == "--send") {
            Handoff.Forward(args);
            return 0;
        }
        return MainWindow.UITest(args);
    }
}
}
