using System;
using System.Linq;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Zhidi {
public partial class MainWindow {
    Window installer;
    Image packageQR;
    TextBlock packageInfo;
    Button installButton;

    static string LocalInterface() {
        var networks = NetworkInterface.GetAllNetworkInterfaces()
            .Where(n => n.OperationalStatus == OperationalStatus.Up &&
                   (n.NetworkInterfaceType == NetworkInterfaceType.Ethernet ||
                    n.NetworkInterfaceType == NetworkInterfaceType.Wireless80211))
            .OrderByDescending(n => n.NetworkInterfaceType == NetworkInterfaceType.Wireless80211);
        foreach (var network in networks) {
            var props = network.GetIPProperties();
            if (!props.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork)) continue;
            foreach (var address in props.UnicastAddresses) {
                if (address.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                var bytes = address.Address.GetAddressBytes();
                if (bytes[0] == 10 || (bytes[0] == 192 && bytes[1] == 168) ||
                    (bytes[0] == 172 && (bytes[1] & 240) == 16))
                    return address.Address + "/" + address.PrefixLength;
            }
        }
        return "";
    }

    void SharePackage() {
        if (installer != null) { installer.Activate(); return; }
        var net = LocalInterface();
        if (net.Length == 0) {
            MessageBox.Show(L.T("请先让这台电脑与手机连接同一个局域网。", "Connect this computer and your mobile device to the same local network first."),
                            L.T("安装直递", "Install Zhidi"));
            return;
        }
        installer = Dialog(L.T("手机和平板安装", "Install on phone or tablet"), 464, 564);
        installer.MaxHeight = SystemParameters.WorkArea.Height - 16;
        var panel = new StackPanel { Margin = new Thickness(25, 20, 25, 20) };
        installer.Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Append(panel, LabelText(L.T("用系统相机扫码下载安装包", "Scan with Camera to download the package"), 20, "#1D1D20", true));
        Append(panel, LabelText(L.T("先用数据线安装 AltStore Classic，然后让设备连同一网络。", "Install AltStore Classic via USB first, then keep devices on the same network."), 13, "#666C77"), 7);
        packageQR = new Image { Width = 218, Height = 218 };
        RenderOptions.SetBitmapScalingMode(packageQR, BitmapScalingMode.NearestNeighbor);
        Append(panel, packageQR, 12);
        packageInfo = LabelText(L.T("正在检查安装包…", "Checking package…"), 13, "#0967CF", true);
        packageInfo.TextAlignment = TextAlignment.Center;
        packageInfo.TextWrapping = TextWrapping.Wrap;
        Append(panel, packageInfo, 8);
        var steps = LabelText(L.T("1   扫码后，在 Safari 下载 Zhidi.ipa。\n2   打开 AltStore → My Apps → ＋，从下载中选它。\n3   保留分享扩展，打开 Background Refresh。\n4   回到直递，点「添加设备」完成配对。",
                                  "1   Scan and download Zhidi.ipa in Safari.\n2   Open AltStore -> My Apps -> +, pick it from Downloads.\n3   Keep the Share Extension and enable Background Refresh.\n4   Return to Zhidi and tap Add device to pair."), 14, "#282C35");
        steps.TextWrapping = TextWrapping.Wrap;
        steps.LineHeight = 25;
        Append(panel, steps, 13);
        var note = LabelText(L.T("仅在本局域网临时提供已校验的安装包。关窗即停止新下载。", "Serves the verified package temporarily on your LAN only. Closing stops sharing."), 12, "#6D737F");
        note.TextWrapping = TextWrapping.Wrap;
        Append(panel, note, 12);
        Append(panel, ActionButton(L.T("完成", "Done"), () => installer.Close(), true), 14);
        installer.Closed += (s, e) => {
            installer = null;
            packageQR.Source = null;
            Post(new { cmd = "unshare" });
        };
        Post(new { cmd = "installer", network = net });
        installer.ShowDialog();
    }
}
}
