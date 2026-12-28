using System;
using System.Text;
using System.IO;
using System.Threading;
using System.Linq;
using System.Diagnostics;
using System.Collections;
using System.Collections.Generic;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using F = System.Windows.Forms;
using W = System.Windows;
using Dict = System.Collections.Generic.Dictionary<string, object>;

namespace Zhidi {
public partial class MainWindow : Window {
    JavaScriptSerializer json = new JavaScriptSerializer();
    TextBlock tag, message, summary, hint, dest, dropMessage, mode;
    ProgressBar bar;
    WrapPanel devices;
    StackPanel recent;
    Button choose, reset;
    List<string> paths = new List<string>();
    Process worker;
    F.NotifyIcon tray;
    F.ToolStripItem trayShow, traySettings, trayStartup, trayFolder, trayGuide, trayQuit;
    string inbox = "", nickname = "", invite = "";
    bool quitting = false, busy = false, ready = false;
    bool autoUpdate = true;
    string pendingUpdateStage;
    Window pairing;
    Image qr;
    TextBox input;
    TextBlock pairNotice, shortCode;
    DispatcherTimer expiry = new DispatcherTimer();
    DateTime deadline;
    static string FileSize(double n) {
        return n >= 1073741824 ? (n / 1073741824).ToString("0.00") + " GiB"
               : n >= 1048576  ? (n / 1048576).ToString("0.0") + " MiB"
               : n >= 1024     ? (n / 1024).ToString("0.0") + " KiB"
                               : n.ToString("0") + " B";
    }
    static string TextValue(Dict d, string k) { return d.ContainsKey(k) ? Convert.ToString(d[k]) : ""; }
    static long NumberValue(Dict d, string k) { return d.ContainsKey(k) ? Convert.ToInt64(d[k]) : 0; }
    static bool IsTrue(Dict d, string k) { return d.ContainsKey(k) && Convert.ToBoolean(d[k]); }
    static string Root {
        get {
#if CHECK
            return Environment.GetEnvironmentVariable("ZHIDI_TEST_INSTALL");
#else
            return AppDomain.CurrentDomain.BaseDirectory;
#endif
        }
    }
    public MainWindow(bool preview) {
        Title = "直递";
        Width = 840;
        Height = 606;
        MinWidth = 690;
        MinHeight = 525;
        WindowStyle = WindowStyle.None;
        System.Windows.Shell.WindowChrome.SetWindowChrome(this, new System.Windows.Shell.WindowChrome {
            CaptionHeight=58, ResizeBorderThickness=new Thickness(6), GlassFrameThickness=new Thickness(0),
            UseAeroCaptionButtons=false, CornerRadius=new CornerRadius(12)
        });
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        FontFamily = new FontFamily("HarmonyOS Sans SC, Microsoft YaHei UI, Segoe UI");
        FontSize = 14;
        UseLayoutRounding = true;
        Background = Brush("#F8FAFC");
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
        Content = Layout();
        AllowDrop = true;
        DragOver += (s, e) => {
            e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
            e.Handled = true;
        };
        Drop += (s, e) => {
            if (e.Data.GetDataPresent(DataFormats.FileDrop))
                Select((string[])e.Data.GetData(DataFormats.FileDrop));
        };
        KeyDown += (s, e) => {
            if (e.Key == Key.V && Keyboard.Modifiers == ModifierKeys.Control && Clipboard.ContainsFileDropList())
                Select(Clipboard.GetFileDropList().Cast<string>());
        };
        if (preview) {
            DrawDevices();
            dest.Text = "下载";
            installButton.Visibility = Visibility.Visible;
            tag.Text = "可接收";
            return;
        }
        tray = new F.NotifyIcon();
        tray.Icon =
            System.Drawing.Icon.ExtractAssociatedIcon(System.Reflection.Assembly.GetExecutingAssembly().Location);
        tray.Text = L.T("直递 · 双击打开", "Zhidi · Double-click to open");
        var menu = new F.ContextMenuStrip();
        trayShow = menu.Items.Add(L.T("显示直递", "Open Zhidi"), null, (s, e) => Restore());
        traySettings = menu.Items.Add(L.T("设置", "Settings"), null, (s, e) => { Restore(); OpenSettings(); });
        trayFolder = menu.Items.Add(L.T("打开文件夹", "Open downloads folder"), null, (s, e) => OpenInbox());
        trayGuide = menu.Items.Add(L.T("安装与使用", "Setup guide"), null, (s, e) => {
            string guide = Path.Combine(Root, "安装与使用.html");
            if (File.Exists(guide)) Process.Start(guide);
        });
        trayQuit = menu.Items.Add(L.T("退出直递", "Quit Zhidi"), null, (s, e) => {
            quitting = true;
            Close();
        });
        tray.ContextMenuStrip = menu;
        tray.DoubleClick += (s, e) => Restore();
#if !CHECK
        tray.Visible = true;
#endif
        Closing += (s, e) => {
            if (!quitting) {
                e.Cancel = true;
                Hide();
            } else
                Stop();
        };
        Application.Current.SessionEnding += (s, e) => {
            quitting = true;
            Stop();
        };
        Start();
    }

    void UpdateTrayLanguage() {
        if (tray == null) return;
        tray.Text = L.T("直递 · 双击打开", "Zhidi · Double-click to open");
        if (trayShow != null) trayShow.Text = L.T("显示直递", "Open Zhidi");
        if (traySettings != null) traySettings.Text = L.T("设置", "Settings");
        if (trayStartup != null) trayStartup.Text = L.T("登录时启动", "Start at login");
        if (trayFolder != null) trayFolder.Text = L.T("打开文件夹", "Open downloads folder");
        if (trayGuide != null) trayGuide.Text = L.T("安装与使用", "Setup guide");
        if (trayQuit != null) trayQuit.Text = L.T("退出直递", "Quit Zhidi");
    }

    void StartUpdateCheck() {
        if (!autoUpdate) return;
        var updater=new Updater(VersionLabel,
            text => Dispatcher.BeginInvoke(new Action(() => Notify(text))),
            stage => Dispatcher.BeginInvoke(new Action(() => ApplyUpdate(stage))));
        updater.Check();
    }
    void ApplyUpdate(string stage) {
        if (busy) { pendingUpdateStage=stage; Notify("更新已下载，当前传输完成后自动安装"); return; }
        var script=Path.Combine(stage,"apply.ps1");
        var body="param([int]$ProcessId,[string]$Stage,[string]$Root)\r\n"+
            "Wait-Process -Id $ProcessId -Timeout 45 -ErrorAction SilentlyContinue\r\n"+
            "$source=Join-Path $Stage '直递'\r\n"+
            "Copy-Item -Path (Join-Path $source '*') -Destination $Root -Recurse -Force\r\n"+
            "Start-Process -FilePath (Join-Path $Root '直递.exe') -WorkingDirectory $Root\r\n"+
            "Remove-Item -LiteralPath (Split-Path $Stage -Parent) -Recurse -Force -ErrorAction SilentlyContinue\r\n";
        File.WriteAllText(script,body,new System.Text.UTF8Encoding(false));
        var psi=new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -File \""+script+"\" -ProcessId "+Process.GetCurrentProcess().Id+" -Stage \""+stage+"\" -Root \""+AppDomain.CurrentDomain.BaseDirectory+"\"") {
            UseShellExecute=false,CreateNoWindow=true
        };
        Process.Start(psi);
        quitting=true;
        Close();
    }

    void Restore() {
        Show();
        WindowState = WindowState.Normal;
        Activate();
    }
    void Start() {
        var rt = Path.Combine(Root, "runtime");
        var pi = new ProcessStartInfo(Path.Combine(rt, "python.exe"),
                                      "-B -X utf8 -u transport.py") { WorkingDirectory = rt,
                                                                      UseShellExecute = false,
                                                                      CreateNoWindow = true,
                                                                      RedirectStandardInput = true,
                                                                      RedirectStandardOutput = true,
                                                                      RedirectStandardError = true,
                                                                      StandardOutputEncoding = Encoding.UTF8,
                                                                      StandardErrorEncoding = Encoding.UTF8 };
        worker = new Process { StartInfo = pi, EnableRaisingEvents = true };
        worker.OutputDataReceived += (s, e) => {
            if (e.Data == null || !e.Data.StartsWith("{")) return;
            Dispatcher.BeginInvoke(new Action(() => {
                try {
                    HandleEvent(json.Deserialize<Dict>(e.Data));
                } catch {
                    message.Text = "正在刷新设备状态";
                }
            }));
        };
        worker.ErrorDataReceived += (s, e) => {};
        worker.Exited += (s, e) => Dispatcher.BeginInvoke(new Action(() => {
            if (!quitting) {
                tag.Text = "连接服务已退出";
                ready = false;
                message.Text = "请从托盘退出并重新打开直递";
            }
        }));
        worker.Start();
        worker.BeginOutputReadLine();
        worker.BeginErrorReadLine();
    }
    void Post(object msg) {
        if (worker == null || worker.HasExited) {
            message.Text = "连接服务不可用";
            return;
        }
        byte[] line = Encoding.UTF8.GetBytes(json.Serialize(msg) + "\n");
        worker.StandardInput.BaseStream.Write(line, 0, line.Length);
        worker.StandardInput.BaseStream.Flush();
    }
    void Stop() {
        if (hotkey != null) { hotkey.Dispose(); hotkey=null; }
        if (tray != null) {
            tray.Visible = false;
            tray.Dispose();
            tray = null;
        }
        try {
            if (worker != null && !worker.HasExited) {
                Post(new { cmd = "quit" });
                worker.StandardInput.Close();
                worker.WaitForExit(1600);
            }
        } catch {
        }
    }
    static BitmapImage DecodeQR(string data) {
        using (var mem = new MemoryStream(Convert.FromBase64String(data))) {
            var bm = new BitmapImage();
            bm.BeginInit();
            bm.CacheOption = BitmapCacheOption.OnLoad;
            bm.StreamSource = mem;
            bm.EndInit();
            bm.Freeze();
            return bm;
        }
    }
    void HandleEvent(Dict e) {
        switch (TextValue(e, "evt")) {
        case "state":
            ready = true;
            LoadDevices(e);
            ProcessNext();
            break;
        case "installer":
            if (installer == null) return;
            if (IsTrue(e, "expired")) {
                packageQR.Source = null;
                packageInfo.Text = "下载已关闭，需要时请重新打开";
            } else if (e.ContainsKey("detail")) {
                packageInfo.Text = TextValue(e, "detail");
            } else {
                packageQR.Source = DecodeQR(TextValue(e, "qr"));
                packageInfo.Text = "扫码下载  ·  10 分钟内有效";
            }
            break;
        case "invite":
            if (pairing == null) return;
            invite = TextValue(e, "code");
            var codeImage = DecodeQR(TextValue(e, "qr"));
            int modules = codeImage.PixelWidth / 7;
            qr.Width = qr.Height = Math.Max(1, 328 / modules) * modules;
            qr.Source = codeImage;
            deadline = DateTime.Now.AddMinutes(5);
            expiry.Start();
            break;
        case "code":
            if (pairing != null && shortCode != null) shortCode.Text = TextValue(e, "code");
            break;
        case "recovery":
            ShowRecovery(TextValue(e, "value"));
            break;
        case "request":
            HandleRequest(e);
            break;
        case "dismissRequest":
            DismissRequest(TextValue(e, "request"));
            break;
        case "paired":
            if (pairing != null) pairing.Close();
            message.Text = L.T("已配对  ·  ", "Paired  ·  ") + TextValue(e, "name");
            bar.Value = 0;
            mode.Text = "";
            break;
        case "route":
            if (pairing != null) pairNotice.Text = TextValue(e, "detail");
            else if (busy) message.Text = TextValue(e, "detail");
            break;
        case "progress":
            bar.Visibility = Visibility.Visible;
            long size = NumberValue(e, "size"), done = NumberValue(e, "done");
            bar.IsIndeterminate = false;
            bar.Value = size > 0 ? 100.0 * done / size : 100;
            mode.Text = TextValue(e, "route") + "  ·  " + FileSize(NumberValue(e, "speed")) + "/s";
            message.Text = (IsTrue(e, "out") ? "发送  " : "接收  ") + TextValue(e, "name") + "   " + (int)bar.Value + "%";
            break;
        case "sent":
            paths.Remove(TextValue(e, "path"));
            break;
        case "finished":
            EndSend(false);
            break;
        case "done":
            ShowResult(e);
            break;
        case "fail":
            bar.Visibility = Visibility.Collapsed;
            if (IsTrue(e, "out")) EndSend(true);
            bar.IsIndeterminate = false;
            bar.Value = 0;
            mode.Text = "";
            message.Text = TextValue(e, "detail");
            message.ToolTip = message.Text;
            if (pairing != null) pairNotice.Text = message.Text;
            break;
        }
    }
    void ShowResult(Dict e) {
        string name = TextValue(e, "name");
        bool outgoing = IsTrue(e, "out");
        message.Text = (outgoing ? "发送完成  ·  " : "已保存  ·  ") + name;
        bar.IsIndeterminate = false;
        bar.Value = 100;
        bar.Visibility = Visibility.Collapsed;
        mode.Text = IsTrue(e, "reused") ? "内容相同，已保留原件" : "校验通过";
        if (!IsVisible && tray != null)
            tray.ShowBalloonTip(2400, outgoing ? "直递已发给 " + TextValue(e, "other") : "直递已收到文件", name, F.ToolTipIcon.Info);
        recent.Children.Remove(hint);
        var row = new DockPanel { Margin = new Thickness(0, 12, 0, 1) };
        var ico = Card(outgoing ? "#e6f1ff" : "#EEF1F6", 7, 7);
        ico.Margin = new Thickness(0, 0, 10, 0);
        ico.Child = LabelText(outgoing ? "↗" : "↙", 16, outgoing ? "#066FE4" : "#4A5363", true);
        DockTo(row, ico, Dock.Left);
        var desc = new StackPanel();
        var file = LabelText(name, 13, "#1C2230", true);
        file.ToolTip = name;
        Append(desc, file);
        Append(desc,
            LabelText((outgoing ? "发给 " : "来自 ") + TextValue(e, "other") + "  ·  " + FileSize(NumberValue(e, "size")) + "  ·  " +
                  TextValue(e, "route") + (IsTrue(e, "reused") ? "  ·  已有相同文件" : NumberValue(e, "offset") > 0 ? "  ·  已续传" : ""),
              12, "#65707F"),
            1);
        row.Children.Add(desc);
        recent.Children.Insert(0, row);
        if (recent.Children.Count > 40) recent.Children.RemoveAt(40);
    }
    void OpenInbox() {
        if (!ready) return;
        try {
            Directory.CreateDirectory(inbox);
            Process.Start("explorer.exe", "\"" + inbox + "\"");
        } catch {
            message.Text = "无法打开目录，请更改接收位置";
        }
    }
    void ChangeFolder() {
        if (!ready) return;
        using (var f = new F.FolderBrowserDialog()) {
            f.Description = "选择直递保存收到文件的目录";
            if (Directory.Exists(inbox)) f.SelectedPath = inbox;
            if (f.ShowDialog() == F.DialogResult.OK) Post(new { cmd = "folder", path = f.SelectedPath });
        }
    }
    void RefreshSelection() {
        summary.Text = paths.Count == 0   ? L.T("拖入要发送的文件", "Drop files to send")
                       : paths.Count == 1 ? Path.GetFileName(paths[0])
                                          : L.T("已选择 " + paths.Count + " 个文件", paths.Count + " files selected");
        summary.ToolTip = paths.Count == 0 ? null : String.Join("\n", paths.Take(10));
        dropMessage.Text = paths.Count == 0 ? L.T("也可以从资源管理器复制后按 Ctrl + V", "Or copy files in Explorer and press Ctrl + V")
                           : busy           ? L.T("正在发送，可收起到托盘", "Sending; you can hide to tray")
                                            : L.T("选择接收设备", "Choose a target device");
        Part<DockPanel>("Selection").Visibility = paths.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
        Part<TextBlock>("SendHint").Text = paths.Count > 0 ? L.T("点击下方设备，发送已选择的文件。", "Click a device below to send selected files.")
                                                           : L.T("将文件拖到设备上，或点设备选取文件。", "Drag files onto a device, or click a device to choose files.");
        choose.IsEnabled = !busy;
        reset.Content = busy ? L.T("取消发送", "Cancel") : L.T("清空选择", "Clear");
    }
    void Clear() {
        if (busy) {
            Post(new { cmd = "cancel" });
            return;
        }
        paths.Clear();
        RefreshSelection();
    }
    void Pick() {
        if (busy) return;
        var d = new Microsoft.Win32.OpenFileDialog { Multiselect = true, Title = L.T("选择要发送的文件", "Choose files to send") };
        if (d.ShowDialog(this) == true) Select(d.FileNames);
    }
    void Select(IEnumerable<string> files) {
        if (busy) return;
        paths = files.Where(File.Exists).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        RefreshSelection();
        if (paths.Count == 0) message.Text = L.T("请拖入文件，文件夹可先打包", "Drop files (zip folders first)");
    }
    void SendTo(string id, string name) {
        if (!ready || busy) return;
        if (paths.Count == 0) Pick();
        if (paths.Count == 0) return;
        busy = true;
        RefreshSelection();
        bar.Visibility = Visibility.Visible;
        bar.IsIndeterminate = true;
        message.Text = L.T("正在连接 ", "Connecting to ") + name;
        mode.Text = "";
        Post(new { cmd = "send", id = id, paths = paths.ToArray() });
    }
    [STAThread]
    public static void Main(string[] args) {
        bool shot = args.Length == 2 && args[0] == "--preview";
        bool fresh;
        using (var m = new Mutex(true, shot ? "Local\\ZhidiPreview" : "Local\\" + Handoff.Name, out fresh)) {
            if (!fresh) {
                if (!shot) Handoff.Forward(args);
                return;
            }
            var a = new Application();
            var w = new MainWindow(shot);
            if (shot) {
                w.Measure(new Size(840, 606));
                w.Arrange(new Rect(0, 0, 840, 606));
                w.UpdateLayout();
                var root = (UIElement)w.Content;
                root.Measure(new Size(840, 606));
                root.Arrange(new Rect(0, 0, 840, 606));
                root.UpdateLayout();
                var img = new RenderTargetBitmap(840, 606, 96, 96, PixelFormats.Pbgra32);
                var bg = new DrawingVisual();
                using (var dc = bg.RenderOpen()) dc.DrawRectangle(w.Background, null, new Rect(0, 0, 840, 606));
                img.Render(bg);
                img.Render(root);
                var png = new PngBitmapEncoder();
                png.Frames.Add(BitmapFrame.Create(img));
                using (var f = File.Create(args[1])) png.Save(f);
                return;
            }
            a.MainWindow = w;
            a.ShutdownMode = ShutdownMode.OnMainWindowClose;
            w.EnableShell();
            w.Accept(args);
            a.Run();
        }
    }
}
}
