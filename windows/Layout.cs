using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using Dict = System.Collections.Generic.Dictionary<string,object>;

namespace Zhidi {
public partial class MainWindow {
    const string Ink = "#1D1D22", Muted = "#69707D", Blue = "#006BDE";
    Grid home;
    TextBlock keyLabel, keyHint;
    readonly HashSet<string> computers = new HashSet<string>();
    readonly Dictionary<string, string> peerPlatforms = new Dictionary<string, string>();
    readonly Dictionary<string, string> peerContacts = new Dictionary<string, string>();
    TextBlock accountLabel;
    T Part<T>(string name) where T : FrameworkElement { return (T)home.FindName(name); }
    static SolidColorBrush Brush(string hex) { return (SolidColorBrush)new BrushConverter().ConvertFrom(hex); }
    static TextBlock LabelText(string s, double size=14, string color=Ink, bool bold=false) {
        return new TextBlock { Text=s, FontSize=size, Foreground=Brush(color),
            FontWeight=bold ? FontWeights.SemiBold : FontWeights.Normal,
            TextTrimming=TextTrimming.CharacterEllipsis, VerticalAlignment=VerticalAlignment.Center };
    }
    static Border Card(string col, int radius=14, int pad=16) {
        return new Border {Background=Brush(col), CornerRadius=new CornerRadius(radius), Padding=new Thickness(pad)};
    }
    static void Append(Panel p, FrameworkElement e, int top=0) {
        e.Margin = new Thickness(0,top,0,0);
        p.Children.Add(e);
    }
    static void DockTo(DockPanel p, UIElement e, Dock d) {
        DockPanel.SetDock(e,d);
        p.Children.Add(e);
    }
    Button ActionButton(string text, Action action, bool strong=false) {
        var b=new Button {Content=text, FontSize=14, Cursor=Cursors.Hand, Tag=new CornerRadius(16),
            Foreground=Brush(strong ? "#FFFFFF" : Blue), Background=Brush(strong ? "#0674E8" : "#EAF2FE"),
            Padding=new Thickness(16,9,16,9), BorderThickness=new Thickness(0),
            Template=(ControlTemplate)home.Resources["Press"]};
        OnClick(b,action);
        return b;
    }
    void OnClick(Button b, Action action) {
        b.Click += (s,e) => {
            try { action(); }
            catch (Exception ex) { MessageBox.Show(ex.Message,"直递"); }
        };
    }
    Button Bind(string name, Action action) {
        var b=Part<Button>(name);
        OnClick(b,action);
        return b;
    }
    FrameworkElement Layout() {
        using (var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream("Home.xaml"))
            home=(Grid)XamlReader.Load(stream);
        Part<Image>("Logo").Source=Artwork.Logo();
        Part<Image>("WelcomeArt").Source=Artwork.Welcome();
        tag=Part<TextBlock>("Tagline");
        dest=Part<TextBlock>("Destination");
        summary=Part<TextBlock>("FileSummary");
        dropMessage=Part<TextBlock>("DropMessage");
        keyLabel=Part<TextBlock>("KeyLabel");
        keyHint=Part<TextBlock>("KeyHint");
        message=Part<TextBlock>("Message");
        mode=Part<TextBlock>("Mode");
        bar=Part<ProgressBar>("Progress");
        devices=Part<WrapPanel>("Devices");
        accountLabel=Part<TextBlock>("AccountLabel");
        recent=new StackPanel();
        hint=LabelText(L.T("本次还没有收发记录","No transfers yet"),14,Muted);
        Append(recent,hint,18);
        Bind("Account",OpenAccount);
        Bind("GetStarted",OpenPair);
        Bind("WelcomeFriend",OpenFriendEntry);
        Bind("Add",OpenPair);
        Bind("AddFriend",OpenFriendEntry);
        Bind("Preferences",OpenSettings);
        Bind("Quick",OpenSettings);
        Bind("History",OpenHistory);
        Bind("Folder",OpenInbox);
        Bind("FolderPicker",ChangeFolder);
        Bind("Minimize",()=>WindowState=WindowState.Minimized);
        var max=Bind("Maximize",()=>WindowState=WindowState==WindowState.Maximized ? WindowState.Normal : WindowState.Maximized);
        StateChanged+=(s,e)=>{
            bool big=WindowState==WindowState.Maximized;
            max.Content=big ? "\uE923" : "\uE922";
            home.Margin=big ? new Thickness(7) : new Thickness(0);
        };
        Bind("Dismiss",Close);
        installButton=Bind("Install",SharePackage);
        choose=Bind("Files",Pick);
        reset=Bind("Reset",Clear);
        var drag=Part<Border>("Dragging");
        DragOver+=(s,e)=>drag.Visibility=e.Data.GetDataPresent(DataFormats.FileDrop) && peerNames.Count==0
            ? Visibility.Visible : Visibility.Collapsed;
        DragLeave+=(s,e)=>drag.Visibility=Visibility.Collapsed;
        Drop+=(s,e)=>drag.Visibility=Visibility.Collapsed;
        return home;
    }

    void OpenFriendEntry() {
        if (accountName.Length == 0) OpenAccount();
        else OpenPair(true);
    }

    void ApplyLanguage() {
        Title = L.T("直递", "Zhidi");
        Part<TextBlock>("AppTitle").Text = L.T("直递", "Zhidi");
        Part<TextBlock>("InstallLabel").Text = L.T("安装到手机", "Install on phone");
        Part<Button>("Install").ToolTip = L.T("安装到手机或平板", "Install on phone or tablet");
        Part<Button>("Account").ToolTip = L.T("账号与亲友", "Account and friends");
        Part<Button>("History").ToolTip = L.T("本次收发", "Recent transfers");
        Part<Button>("Preferences").ToolTip = L.T("设置", "Settings");
        Part<Button>("Dismiss").ToolTip = L.T("收起到托盘", "Hide to tray");
        Part<TextBlock>("WelcomeTitle").Text = L.T("添加你的第一台设备", "Add your first device");
        Part<TextBlock>("WelcomeSubtitle").Text = L.T("手机和平板扫码，电脑用短码连接。配对一次，随时互传。",
                                                      "Scan a QR code on mobile, or use a short code on PC. Pair once, transfer anytime.");
        Part<TextBlock>("GetStartedLabel").Text = L.T("添加设备", "Add device");
        Part<TextBlock>("WelcomeFriendLabel").Text = L.T("邀请亲友", "Invite a friend");
        Part<Button>("AddFriend").Content = L.T("邀请亲友", "Invite a friend");
        Part<Button>("Add").Content = L.T("＋  添加设备", "+  Add device");
        Part<TextBlock>("DevicesTitle").Text = L.T("我的设备与亲友", "Devices & friends");
        Part<TextBlock>("DraggingLabel").Text = L.T("松开以添加文件", "Drop files to add");
        Part<TextBlock>("FilesLabel").Text = L.T("选取文件", "Choose files");
        Part<TextBlock>("ReceiveToLabel").Text = L.T("接收至  ", "Save to  ");
        Part<Button>("FolderPicker").ToolTip = L.T("更改接收位置", "Change folder");
        accountLabel.Text = accountName.Length > 0 ? accountName : L.T("我的账号", "My account");
        if (ready) {
            tag.Text = L.T("可接收", "Ready");
            tag.ToolTip = nickname + L.T("  ·  优先直连", "  ·  Direct preferred");
        } else {
            tag.Text = L.T("正在启动", "Starting");
        }
        if (inbox.Length > 0) dest.Text = FolderName(inbox);
        hint.Text = L.T("本次还没有收发记录", "No transfers yet");
        RefreshSelection();
        DrawDevices();
        UpdateTrayLanguage();
    }

    void LoadDevices(Dict e) {
        nickname=TextValue(e,"name");
        accountName=TextValue(e,"account");
        accountId=TextValue(e,"accountId");
        accountLabel.Text=accountName.Length>0 ? accountName : L.T("我的账号","My account");
        tag.Text=L.T("可接收","Ready");
        tag.ToolTip=nickname+L.T("  ·  优先直连","  ·  Direct preferred");
        inbox=TextValue(e,"folder");
        dest.Text=FolderName(inbox);
        dest.ToolTip=inbox;
        installButton.Visibility=IsTrue(e,"hasPackage") ? Visibility.Visible : Visibility.Collapsed;
        peerNames.Clear();
        computers.Clear();
        peerPlatforms.Clear();
        peerContacts.Clear();
        foreach (Dict peer in (IEnumerable)e["peers"]) {
            string id=TextValue(peer,"id");
            peerNames[id]=TextValue(peer,"name");
            if (IsTrue(peer,"pc")) computers.Add(id);
            string plat=TextValue(peer,"platform");
            if (plat.Length>0) peerPlatforms[id]=plat;
            string contact=TextValue(peer,"contact");
            if (contact.Length>0) peerContacts[id]=contact;
        }
        DrawDevices();
        if (links!=null) {
            try { links.Sync(peerNames); links.SyncContextMenu(peerNames); }
            catch (Exception) { message.Text=L.T("右键菜单更新失败，仍可在此窗口发送","Context menu update failed; you can still send here"); }
        }
    }
    static string FolderName(string path) {
        string leaf=Path.GetFileName(path.TrimEnd('\\'));
        return leaf=="Downloads" ? L.T("下载","Downloads") : String.IsNullOrEmpty(leaf) ? path : leaf;
    }
    void DrawDevices() {
        devices.Children.Clear();
        bool empty=peerNames.Count==0;
        Part<Grid>("Welcome").Visibility=empty ? Visibility.Visible : Visibility.Collapsed;
        Part<Grid>("Connected").Visibility=empty ? Visibility.Collapsed : Visibility.Visible;
        RefreshQuickHint();
        foreach(var item in peerNames) {
            string id=item.Key, name=item.Value;
            var tile=ActionButton("",()=>SendTo(id,name));
            tile.Background=Brushes.Transparent;
            tile.Padding=new Thickness(9,14,9,14);
            var body=new StackPanel {Width=169};
            string contactId;
            bool isFriend=peerContacts.TryGetValue(id, out contactId) && contactId.Length>0;
            string plat;
            peerPlatforms.TryGetValue(id, out plat);
            bool isAndroid=String.Equals(plat,"android",StringComparison.OrdinalIgnoreCase);
            bool isTablet=String.Equals(plat,"ipados",StringComparison.OrdinalIgnoreCase) || name.IndexOf("pad",StringComparison.OrdinalIgnoreCase)>=0;
            string kind=computers.Contains(id) ? "pc" : isTablet ? "tablet" : "phone";
            if (isFriend) {
                var avatar=new Border {
                    Width=84, Height=84, CornerRadius=new CornerRadius(42),
                    Background=Brush("#E1EFFF"), HorizontalAlignment=HorizontalAlignment.Center,
                    Margin=new Thickness(0,9,0,9)
                };
                var initial=LabelText(name.Length>0 ? name.Substring(0,1) : "?", 30, Blue, true);
                initial.HorizontalAlignment=HorizontalAlignment.Center;
                avatar.Child=initial;
                body.Children.Add(avatar);
            } else {
                body.Children.Add(new Image {Width=134, Height=102, Source=Artwork.Device(kind)});
            }
            var title=LabelText(DisplayName(id),15,Ink,true);
            title.TextAlignment=TextAlignment.Center;
            Append(body,title,10);
            bool quick=QuickTarget()==id && shortcut.Enabled;
            string platLabel=isFriend
                ? L.T("亲友 · ","Friend · ") + (contactId.Length>8 ? contactId.Substring(0,8) : contactId)
                : kind=="pc" ? "Windows" : isAndroid ? "Android" : kind=="tablet" ? "iPadOS" : "iOS";
            var caption=LabelText(quick ? shortcut.Label+L.T("  快速发送","  Quick send") : platLabel,12,quick ? Blue : Muted);
            caption.TextAlignment=TextAlignment.Center;
            Append(body,caption,5);
            tile.Content=body;
            tile.ToolTip=L.T("发给 ","Send to ")+name+L.T(" · 右键管理"," · Right-click to manage");
            tile.ContextMenu=PeerMenu(id,name);
            tile.AllowDrop=true;
            tile.DragOver+=(s,e)=>{
                e.Effects=e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
                tile.Background=Brush("#E6F1FF");
                e.Handled=true;
            };
            tile.DragLeave+=(s,e)=>tile.Background=Brushes.Transparent;
            tile.Drop+=(s,e)=>{
                tile.Background=Brushes.Transparent;
                e.Handled=true;
                if (e.Data.GetDataPresent(DataFormats.FileDrop))
                    Deliver(id,(string[])e.Data.GetData(DataFormats.FileDrop));
            };
            devices.Children.Add(tile);
        }
    }
    string DisplayName(string id) {
        string name=peerNames[id];
        return peerNames.Values.Count(n=>n==name)>1 ? name+" · "+id.Substring(0,5) : name;
    }
    ContextMenu PeerMenu(string id,string name) {
        var menu=new ContextMenu();
        var pin=new MenuItem { Header=L.T("设为快速发送目标","Set as quick-send target"), IsChecked=id==QuickTarget() };
        pin.Click+=(s,e)=>SaveQuick(shortcut,id);
        menu.Items.Add(pin);
        var forget=new MenuItem {Header=L.T("取消配对","Remove pairing")};
        forget.Click+=(s,e)=>{
            if(MessageBox.Show(L.T("取消与「"+name+"」的配对？","Remove pairing with \""+name+"\"?"), L.T("直递","Zhidi"),MessageBoxButton.OKCancel)==MessageBoxResult.OK)
                Post(new {cmd="forget",id=id});
        };
        menu.Items.Add(forget);
        return menu;
    }
}
}
