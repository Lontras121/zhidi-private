using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Input;
using W = System.Windows;

namespace Zhidi {
public partial class MainWindow {
    Window Dialog(string title, int width, int height) {
        return new Window { Title = title,
                            Owner = this,
                            Background = Brush("#F4F5F9"),
                            Width = width,
                            Height = height,
                            ResizeMode = ResizeMode.NoResize,
                            WindowStartupLocation = WindowStartupLocation.CenterOwner,
                            FontFamily = FontFamily,
                            FontSize = 14 };
    }
    void Rename() {
        var w = Dialog(L.T("本机名称", "Device name"), 370, 205);
        var panel = new StackPanel { Margin = new Thickness(22) };
        w.Content = panel;
        Append(panel, LabelText(L.T("在其他设备上看到的名字", "Name shown on other devices"), 14, "#1D1D20", true));
        var field = new TextBox { Text = nickname, MaxLength = 36, Padding = new Thickness(8) };
        Append(panel, field, 10);
        Append(panel, ActionButton(L.T("保存", "Save"), () => {
                if (!String.IsNullOrWhiteSpace(field.Text)) {
                    Post(new { cmd = "rename", name = field.Text });
                    w.Close();
                }
            }, true), 12);
        w.ShowDialog();
    }
    void OpenPair() { OpenPair(false); }
    void OpenPair(bool friend) {
        if (!ready) {
            message.Text = L.T("正在启动，请稍候", "Starting, please wait");
            return;
        }
        if (friend && accountName.Length == 0) {
            OpenAccount();
            return;
        }
        if (pairing != null) {
            pairing.Activate();
            return;
        }
        pairing = Dialog(friend ? L.T("邀请或添加亲友", "Invite or add a friend") : L.T("配对自己的设备", "Pair your own device"), 780, 520);
        pairing.MaxHeight = SystemParameters.WorkArea.Height - 12;
        var columns = new DockPanel { Margin = new Thickness(19) };
        pairing.Content = new ScrollViewer { Content = columns, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        var left = new StackPanel { Width = 345, Margin = new Thickness(0, 0, 18, 0) };
        DockTo(columns, left, Dock.Left);
        var panel = new StackPanel();
        var right = Card("#FFFFFF", 16, 20);
        right.Child = panel;
        columns.Children.Add(right);

        Append(left, LabelText(friend ? L.T("亲友扫码加入", "Friend scans QR code") : L.T("手机或平板扫码", "Scan on phone or tablet"), 19, "#1D1D20", true));
        Append(left, LabelText(friend ? L.T("对方在直递里点「邀请亲友」扫描下方二维码。", "Have your friend tap Invite a friend and scan below.")
                                      : L.T("在直递里点添加设备，扫描下方二维码。", "Open Zhidi on mobile, tap Add device, and scan below."), 13, "#666C77"), 6);
        qr = new Image { Height = 321, Width = 321, SnapsToDevicePixels = true };
        RenderOptions.SetBitmapScalingMode(qr, BitmapScalingMode.NearestNeighbor);
        var frame = new Grid { Height = 333 };
        frame.Children.Add(qr);
        Append(left, frame, 6);
        pairNotice = LabelText(L.T("正在准备配对…", "Preparing…"), 13, "#585F6B");
        pairNotice.TextAlignment = TextAlignment.Center;
        pairNotice.TextWrapping = TextWrapping.Wrap;
        Append(left, pairNotice, 4);

        Append(panel, LabelText(friend ? L.T("亲友短码邀请", "Friend short code") : L.T("两台电脑配对", "Pair two computers"), 19, "#1D1D20", true));
        Append(panel, LabelText(friend ? L.T("生成 12 位短码发给亲友，或输入对方的邀请码。", "Share a 12-char code with a friend, or enter theirs.")
                                       : L.T("在这台电脑显示短码，在另一台输入。", "Show a short code here and enter it on the other PC."), 13, "#666C77"), 6);
        Append(panel, ActionButton(L.T("显示本机短码", "Show short code"), () => {
            if (invite.Length > 0) Post(new { cmd = "code" });
        }), 17);
        shortCode = LabelText("", 23, "#0967CF", true);
        shortCode.TextAlignment = TextAlignment.Center;
        shortCode.FontFamily = new FontFamily("Consolas");
        Append(panel, shortCode, 11);
        Append(panel, LabelText(friend ? L.T("或输入亲友的 12 位邀请码", "Or enter friend's 12-char code") : L.T("或输入对方的 12 位短码", "Or enter the 12-char short code"), 14, "#20252A", true), 17);
        var join = new DockPanel();
        Action connect = () => {
            if (String.IsNullOrWhiteSpace(input.Text)) {
                input.Focus();
                return;
            }
            pairNotice.Text = friend ? L.T("等待对方确认…", "Waiting for approval…") : L.T("正在连接对方…", "Connecting…");
            Post(new { cmd = "pair", code = input.Text.Trim(), friend = friend });
        };
        var connectButton = ActionButton(L.T("连接", "Connect"), connect, true);
        connectButton.Margin = new Thickness(8, 0, 0, 0);
        DockTo(join, connectButton, Dock.Right);
        input = new TextBox { Padding = new Thickness(10,4,10,4), MaxLength = 4096, Height = 36,
                              BorderThickness = new Thickness(0), Background=Brushes.Transparent,
                              VerticalContentAlignment = VerticalAlignment.Center };
        input.KeyDown += (s, e) => { if (e.Key == Key.Enter) connect(); };
        input.ToolTip = friend ? L.T("输入亲友的 12 位短码，或粘贴完整邀请码", "Enter friend's 12-char code or paste full invitation")
                               : L.T("输入另一台电脑的 12 位短码，或粘贴完整码", "Enter the other computer's 12-char code or paste full code");
        var field = Card("#F2F4F8",10,1);
        field.Child = input;
        join.Children.Add(field);
        Append(panel, join, 9);
        var text = LabelText(friend
            ? L.T("双方使用各自账号。添加后，亲友每次发文件都需要你确认才会接收。", "Both people use their own account. Each incoming file from a friend requires your approval.")
            : L.T("也可以复制完整码，在另一台电脑的输入框粘贴。每个码限用一次，请勿发给他人。", "You can also copy the full code and paste it on the other PC. One use only; keep it private."), 13, "#6D737F");
        text.TextWrapping = TextWrapping.Wrap;
        text.LineHeight = 21;
        Append(panel, text, 17);
        var row = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center,
                                   Orientation = Orientation.Horizontal };
        row.Children.Add(ActionButton(L.T("复制完整码", "Copy full code"), () => {
            if (invite.Length > 0) {
                Clipboard.SetText(invite);
                pairNotice.Text = L.T("已复制，请在对方设备粘贴", "Copied; paste on the other device");
            }
        }));
        var renew = ActionButton(L.T("刷新", "Refresh"), () => {
            invite = "";
            shortCode.Text = "";
            pairNotice.Text = L.T("正在准备配对…", "Preparing…");
            qr.Source = null;
            Post(new { cmd = "invite", friend = friend });
        });
        renew.Margin = new Thickness(9, 0, 0, 0);
        row.Children.Add(renew);
        Append(panel, row, 16);
        invite = "";
        expiry.Interval = TimeSpan.FromSeconds(1);
        EventHandler tick = (s, e) => {
            TimeSpan t = deadline - DateTime.Now;
            if (t.TotalSeconds <= 0) {
                expiry.Stop();
                shortCode.Text = "";
                qr.Source = null;
                invite = "";
                pairNotice.Text = L.T("配对码已过期，请刷新", "Code expired, please refresh");
            } else if (pairNotice.Text.StartsWith("正在准备") || pairNotice.Text.StartsWith("剩余") ||
                       pairNotice.Text.StartsWith("Preparing") || pairNotice.Text.EndsWith("one use only"))
                pairNotice.Text = L.T("剩余 " + t.ToString(@"m\:ss") + "  ·  一次有效",
                                      t.ToString(@"m\:ss") + " left  ·  one use only");
        };
        expiry.Tick += tick;
        pairing.Closed += (s, e) => {
            expiry.Stop();
            expiry.Tick -= tick;
            pairing = null;
            invite = "";
            Post(new { cmd = "dismiss" });
        };
        Post(new { cmd = "invite", friend = friend });
        pairing.ShowDialog();
    }
}
}
