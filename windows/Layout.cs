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
        recent=new StackPanel();
        hint=LabelText("本次还没有收发记录",14,Muted);
        Append(recent,hint,18);
        Bind("GetStarted",OpenPair);
        Bind("Add",OpenPair);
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

    void LoadDevices(Dict e) {
        nickname=TextValue(e,"name");
        tag.Text="可接收";
        tag.ToolTip=nickname+"  ·  优先直连";
        inbox=TextValue(e,"folder");
        dest.Text=FolderName(inbox);
        dest.ToolTip=inbox;
        installButton.Visibility=IsTrue(e,"hasPackage") ? Visibility.Visible : Visibility.Collapsed;
        peerNames.Clear();
        computers.Clear();
        foreach (Dict peer in (IEnumerable)e["peers"]) {
            string id=TextValue(peer,"id");
            peerNames[id]=TextValue(peer,"name");
            if (IsTrue(peer,"pc")) computers.Add(id);
        }
        DrawDevices();
        if (links!=null) {
            try { links.Sync(peerNames); links.SyncContextMenu(peerNames); }
            catch (Exception) { message.Text="右键菜单更新失败，仍可在此窗口发送"; }
        }
    }
    static string FolderName(string path) {
        string leaf=Path.GetFileName(path.TrimEnd('\\'));
        return leaf=="Downloads" ? "下载" : String.IsNullOrEmpty(leaf) ? path : leaf;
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
            string kind=computers.Contains(id) ? "pc" : name.IndexOf("pad",StringComparison.OrdinalIgnoreCase)>=0 ? "tablet" : "phone";
            body.Children.Add(new Image {Width=134, Height=102, Source=Artwork.Device(kind)});
            var title=LabelText(DisplayName(id),15,Ink,true);
            title.TextAlignment=TextAlignment.Center;
            Append(body,title,10);
            bool quick=QuickTarget()==id && shortcut.Enabled;
            var caption=LabelText(quick ? shortcut.Label+"  快速发送" : kind=="pc" ? "Windows" : kind=="tablet" ? "iPadOS" : "iOS",12,quick ? Blue : Muted);
            caption.TextAlignment=TextAlignment.Center;
            Append(body,caption,5);
            tile.Content=body;
            tile.ToolTip="发给 "+name+" · 右键管理";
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
        var pin=new MenuItem { Header="设为快速发送目标", IsChecked=id==QuickTarget() };
        pin.Click+=(s,e)=>SaveQuick(shortcut,id);
        menu.Items.Add(pin);
        var forget=new MenuItem {Header="取消配对"};
        forget.Click+=(s,e)=>{
            if(MessageBox.Show("取消与「"+name+"」的配对？", "直递",MessageBoxButton.OKCancel)==MessageBoxResult.OK)
                Post(new {cmd="forget",id=id});
        };
        menu.Items.Add(forget);
        return menu;
    }
}
}
