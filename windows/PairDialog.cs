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
        var w = Dialog("本机名称", 370, 205);
        var panel = new StackPanel { Margin = new Thickness(22) };
        w.Content = panel;
        Append(panel, LabelText("在其他设备上看到的名字", 14, "#1D1D20", true));
        var field = new TextBox { Text = nickname, MaxLength = 36, Padding = new Thickness(8) };
        Append(panel, field, 10);
        Append(panel, ActionButton("保存", () => {
                if (!String.IsNullOrWhiteSpace(field.Text)) {
                    Post(new { cmd = "rename", name = field.Text });
                    w.Close();
                }
            }, true), 12);
        w.ShowDialog();
    }
    void OpenPair() {
        if (!ready) {
            message.Text = "正在启动，请稍候";
            return;
        }
        if (pairing != null) {
            pairing.Activate();
            return;
        }
        pairing = Dialog("配对自己的设备", 780, 510);
        pairing.MaxHeight = SystemParameters.WorkArea.Height - 12;
        var columns = new DockPanel { Margin = new Thickness(19) };
        pairing.Content = new ScrollViewer { Content = columns, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        var left = new StackPanel { Width = 345, Margin = new Thickness(0, 0, 18, 0) };
        DockTo(columns, left, Dock.Left);
        var panel = new StackPanel();
        var right = Card("#FFFFFF", 16, 20);
        right.Child = panel;
        columns.Children.Add(right);

        Append(left, LabelText("手机或平板扫码", 19, "#1D1D20", true));
        Append(left, LabelText("在直递里点添加设备，扫描下方二维码。", 13, "#666C77"), 6);
        qr = new Image { Height = 321, Width = 321, SnapsToDevicePixels = true };
        RenderOptions.SetBitmapScalingMode(qr, BitmapScalingMode.NearestNeighbor);
        var frame = new Grid { Height = 333 };
        frame.Children.Add(qr);
        Append(left, frame, 6);
        pairNotice = LabelText("正在准备配对…", 13, "#585F6B");
        pairNotice.TextAlignment = TextAlignment.Center;
        pairNotice.TextWrapping = TextWrapping.Wrap;
        Append(left, pairNotice, 4);

        Append(panel, LabelText("两台电脑配对", 19, "#1D1D20", true));
        Append(panel, LabelText("在这台电脑显示短码，在另一台输入。", 13, "#666C77"), 6);
        Append(panel, ActionButton("显示本机短码", () => {
            if (invite.Length > 0) Post(new { cmd = "code" });
        }), 17);
        shortCode = LabelText("", 23, "#0967CF", true);
        shortCode.TextAlignment = TextAlignment.Center;
        shortCode.FontFamily = new FontFamily("Consolas");
        Append(panel, shortCode, 11);
        Append(panel, LabelText("或输入对方的 12 位短码", 14, "#20252A", true), 17);
        var join = new DockPanel();
        Action connect = () => {
            if (String.IsNullOrWhiteSpace(input.Text)) {
                input.Focus();
                return;
            }
            pairNotice.Text = "正在连接对方…";
            Post(new { cmd = "pair", code = input.Text.Trim() });
        };
        var connectButton = ActionButton("连接", connect, true);
        connectButton.Margin = new Thickness(8, 0, 0, 0);
        DockTo(join, connectButton, Dock.Right);
        input = new TextBox { Padding = new Thickness(10,4,10,4), MaxLength = 4096, Height = 36,
                              BorderThickness = new Thickness(0), Background=Brushes.Transparent,
                              VerticalContentAlignment = VerticalAlignment.Center };
        input.KeyDown += (s, e) => { if (e.Key == Key.Enter) connect(); };
        input.ToolTip = "输入另一台电脑的 12 位短码，或粘贴完整码";
        var field = Card("#F2F4F8",10,1);
        field.Child = input;
        join.Children.Add(field);
        Append(panel, join, 9);
        var text = LabelText("也可以复制完整码，在另一台电脑的输入框粘贴。每个码限用一次，请勿发给他人。", 13, "#6D737F");
        text.TextWrapping = TextWrapping.Wrap;
        text.LineHeight = 21;
        Append(panel, text, 17);
        var row = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center,
                                   Orientation = Orientation.Horizontal };
        row.Children.Add(ActionButton("复制完整码", () => {
            if (invite.Length > 0) {
                Clipboard.SetText(invite);
                pairNotice.Text = "已复制，请在另一台电脑粘贴";
            }
        }));
        var renew = ActionButton("刷新", () => {
            invite = "";
            shortCode.Text = "";
            pairNotice.Text = "正在准备配对…";
            qr.Source = null;
            Post(new { cmd = "invite" });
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
                pairNotice.Text = "配对码已过期，请刷新";
            } else if (pairNotice.Text.StartsWith("正在准备") || pairNotice.Text.StartsWith("剩余"))
                pairNotice.Text = "剩余 " + t.ToString(@"m\:ss") + "  ·  一次有效";
        };
        expiry.Tick += tick;
        pairing.Closed += (s, e) => {
            expiry.Stop();
            expiry.Tick -= tick;
            pairing = null;
            invite = "";
            Post(new { cmd = "dismiss" });
        };
        Post(new { cmd = "invite" });
        pairing.ShowDialog();
    }
}
}
