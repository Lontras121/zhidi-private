using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using System.IO;
using System.Linq;

namespace Zhidi {
public partial class MainWindow {
    static void Capture(Window w, string key) {
        w.UpdateLayout();
        FrameworkElement element = (FrameworkElement)w.Content;
        ScrollViewer scroll = element as ScrollViewer;
        if (scroll != null) Console.WriteLine(key + " overflow pixels " + scroll.ScrollableHeight);
        int x = (int)Math.Ceiling(w.ActualWidth), y = (int)Math.Ceiling(w.ActualHeight);
        var image = new RenderTargetBitmap(x, y, 96, 96, PixelFormats.Pbgra32);
        var bg = new DrawingVisual();
        using (var dc = bg.RenderOpen()) {
            dc.DrawRectangle(w.Background, null, new Rect(0, 0, x, y));

        }
        image.Render(bg);
        image.Render(element);
        var png = new PngBitmapEncoder();
        png.Frames.Add(BitmapFrame.Create(image));
        using (var f = File.Create(Path.Combine("build", key + ".png"))) png.Save(f);
    }
    void CheckScreens() {
        ShowActivated = false;
        ShowInTaskbar = false;
        Opacity = 0;
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = -6000;
        Show();
        nickname = "我的电脑";
        dest.Text = "下载";
        Clear();
        message.Text = mode.Text = "";
        Capture(this, "home");
        peerNames["device-computer"] = "书房电脑";
        computers.Add("device-computer");
        peerNames["device-phone"] = "iPhone 15";
        peerNames["device-tablet"] = "iPad Air";
        DrawDevices();
        Capture(this, "devices");
        var settingsTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(280) };
        settingsTimer.Tick += (s, e) => {
            settingsTimer.Stop();
            var settings = OwnedWindows.Cast<Window>().Single(w => w.Title=="设置");
            Capture(settings,"settings");
            settings.Close();
        };
        settingsTimer.Start();
        OpenSettings();
        peerNames.Clear();
        computers.Clear();
        DrawDevices();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(650) };
        int step = 0;
        timer.Tick += (s, e) => {
            if (++step > 12) {
                timer.Stop();
                if (pairing != null) pairing.Close();
                if (installer != null) installer.Close();
                return;
            }
            if (pairing != null && qr.Source != null) {
                shortCode.Text = "ABCD-EFGH-JKMN";
                pairNotice.Text = "剩余 4:58  ·  一次有效";
                Capture(pairing, "pair");
                pairing.Close();
                timer.Stop();
            }
            if (installer != null && packageQR.Source != null) {
                Capture(installer, "install");
                installer.Close();
                timer.Stop();
            }
        };
        timer.Start();
        OpenPair();
        AssertUI(step <= 12, "pair view timeout");
        Console.WriteLine("LAN network found: " + (LocalInterface().Length > 0));
        if (installButton.Visibility == Visibility.Visible && LocalInterface().Length > 0) {
            step=0;
            timer.Start();
            SharePackage();
            AssertUI(step <= 12, "package view timeout");
        }
        Hide();
    }
}
}
