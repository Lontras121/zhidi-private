using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using F=System.Windows.Forms;

namespace Zhidi {
public partial class MainWindow {
    const string Latest="https://github.com/Lontras121/zhidi-private/releases/latest";
    readonly string preferences=Path.Combine(Environment.GetEnvironmentVariable("LOCALAPPDATA"),"Zhidi","quick-send.json");
    ExplorerShortcut hotkey;
    Shortcut shortcut=new Shortcut();
    string pinned="";

    void EnableQuickSend() {
        try {
            if (File.Exists(preferences)) {
                var options=json.Deserialize<Dictionary<string,string>>(File.ReadAllText(preferences));
                shortcut=new Shortcut(options["key"]);
                pinned=options["target"] ?? "";
                if (options.ContainsKey("autoUpdate")) autoUpdate=String.Equals(options["autoUpdate"],"True",StringComparison.OrdinalIgnoreCase);
            }
        } catch (Exception) { message.Text="快捷设置读取失败，已恢复默认键"; }
        hotkey=new ExplorerShortcut(this,shortcut,QuickSend,()=>Notify("快捷键已被占用，请在设置中更换。"));
        RefreshQuickHint();
    }
    void SaveQuick(Shortcut key,string target) {
        Directory.CreateDirectory(Path.GetDirectoryName(preferences));
        File.WriteAllText(preferences,json.Serialize(new {key=key.Label,target=target,autoUpdate=autoUpdate.ToString()}));
        shortcut=key;
        pinned=target;
        if (hotkey!=null) hotkey.Set(key);
        DrawDevices();
    }
    string QuickTarget() {
        if (pinned.Length>0) return peerNames.ContainsKey(pinned) ? pinned : null;
        return computers.Count==1 ? computers.First() : null;
    }
    void RefreshQuickHint() {
        var id=QuickTarget();
        keyLabel.Text=shortcut.Label;
        keyHint.Text=!shortcut.Enabled ? "快捷键已关" : id==null ? "快速发送" : "发给 "+DisplayName(id);
        Part<Button>("Quick").ToolTip=id!=null && shortcut.Enabled
            ? "在文件资源管理器中按 "+shortcut.Label+" 直接发给 "+DisplayName(id) : "设置快速发送";
    }
    void Notify(string text) {
        message.Text=text;
        if (tray!=null && !IsActive) tray.ShowBalloonTip(2300,"直递",text,F.ToolTipIcon.Info);
    }
    void QuickSend(string[] files) {
        if (files==null) { Notify("请在当前文件夹选择文件，文件夹可先打包。"); return; }
        if (files.Length==0) { Notify("先选中文件，再按 "+shortcut.Label+"。"); return; }
        var id=QuickTarget();
        if (id!=null) { Deliver(id,files); return; }
        Accept(new[]{"--pick"}.Concat(files).ToArray());
        message.Text=peerNames.Count==0 ? "先添加一台设备，已保留所选文件。" : "请在设置中指定快速发送的目标设备。";
    }
    void Deliver(string id,string[] files) {
        if (!peerNames.ContainsKey(id)) { Notify("该设备已取消配对"); return; }
        bool queued=busy;
        Accept(new[]{"--send",id}.Concat(files).ToArray());
        if (queued) Notify("已排队，完成当前传输后发给 "+DisplayName(id));
    }
    Button Choice(string name, IList<string> options, int current, Action<int> chooseValue) {
        var label=LabelText(options[current],13,Blue);
        label.MaxWidth=232;
        var menu=new ContextMenu();
        var row=new DockPanel { LastChildFill=true, Width=340 };
        var arrow=LabelText("\uE70D",12,Muted);
        arrow.FontFamily=new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");
        arrow.Margin=new Thickness(9,0,0,0);
        DockTo(row,arrow,Dock.Right);
        DockTo(row,label,Dock.Right);
        row.Children.Add(LabelText(name,14,Ink,true));
        var button=ActionButton("",()=>menu.IsOpen=true);
        button.Content=row;
        button.Background=Brushes.Transparent;
        button.Padding=new Thickness(13,13,13,13);
        menu.PlacementTarget=button;
        menu.Placement=System.Windows.Controls.Primitives.PlacementMode.Bottom;
        for (int i=0;i<options.Count;i++) {
            int index=i;
            var entry=new MenuItem { Header=options[i],IsChecked=i==current };
            entry.Click+=(s,e)=>{
                foreach(MenuItem item in menu.Items) item.IsChecked=item==entry;
                label.Text=options[index];
                chooseValue(index);
            };
            menu.Items.Add(entry);
        }
        return button;
    }
    void OpenSettings() {
        var w=Dialog("设置",456,438);
        var panel=new StackPanel { Margin=new Thickness(24,20,24,16) };
        w.MaxHeight=SystemParameters.WorkArea.Height-20;
        w.Content=new ScrollViewer { Content=panel,VerticalScrollBarVisibility=ScrollBarVisibility.Auto };
        Append(panel,LabelText("快速发送",22,Ink,true));
        var intro=LabelText("在文件资源管理器选中文件，按快捷键直接发出。",13,Muted);
        intro.TextWrapping=TextWrapping.Wrap;
        Append(panel,intro,6);
        var block=Card("#FFFFFF",15,6);
        var options=new StackPanel();
        block.Child=options;
        string key=shortcut.Label, target=pinned;
        var ids=new List<string>{""};
        var names=new List<string>{"自动 · 仅一台电脑时直发"};
        foreach(var id in peerNames.Keys) { ids.Add(id); names.Add(DisplayName(id)); }
        if(pinned.Length>0 && !peerNames.ContainsKey(pinned)) { ids.Add(pinned); names.Add("已移除，请重新选择"); }
        var shortcutRow=new DockPanel { Margin=new Thickness(0,0,0,2) };
        var shortcutLabel=LabelText("快捷键",14,Ink,true);
        DockTo(shortcutRow,shortcutLabel,Dock.Left);
        var shortcutBox=new TextBox { Text=key, Width=160, Height=34, FontSize=14, Padding=new Thickness(10,5,10,5),
            HorizontalContentAlignment=HorizontalAlignment.Center, ToolTip="例如 F1、Ctrl+1、Alt+S，填写“关闭”可停用" };
        DockTo(shortcutRow,shortcutBox,Dock.Right);
        options.Children.Add(shortcutRow);
        var shortcutNote=LabelText("支持 F1–F24、字母和数字，可加 Ctrl、Alt、Shift。",12,Muted);
        shortcutNote.Margin=new Thickness(0,2,0,12);
        options.Children.Add(shortcutNote);
        options.Children.Add(new Border {Height=1,Margin=new Thickness(12,0,12,0),Background=Brush("#ECEEF2")});
        options.Children.Add(Choice("接收设备",names,ids.IndexOf(pinned),i=>target=ids[i]));
        Append(panel,block,16);
        var note=LabelText("选定目标后，发送前不再询问。其他应用的按键保持原样。",12,Muted);
        note.TextWrapping=TextWrapping.Wrap;
        note.LineHeight=18;
        Append(panel,note,9);
        var updates=new CheckBox { Content="启动时自动检查并安装更新", IsChecked=autoUpdate, FontSize=13, Foreground=Brush(Muted), Margin=new Thickness(0,0,0,2) };
        Append(panel,updates,8);
        var line=new DockPanel();
        DockTo(line,ActionButton("修改名称",Rename),Dock.Right);
        var title=LabelText(nickname,14,Ink,true);
        line.Children.Add(title);
        w.Activated+=(s,e)=>title.Text=nickname;
        Append(panel,line,17);
        var update=new DockPanel();
        DockTo(update,ActionButton("查看新版",()=>Process.Start(Latest)),Dock.Right);
        update.Children.Add(LabelText("直递   "+VersionLabel,13,Muted));
        Append(panel,update,8);
        var save=ActionButton("完成",()=>{
            try { autoUpdate=updates.IsChecked==true; SaveQuick(new Shortcut(shortcutBox.Text),target); w.Close(); }
            catch (ArgumentException ex) { Notify(ex.Message); shortcutBox.Focus(); shortcutBox.SelectAll(); }
        },true);
        save.IsDefault=true;
        Append(panel,save,18);
        w.ShowDialog();
    }
    void OpenHistory() {
        var w=Dialog("本次收发",500,484);
        var view=new ScrollViewer {Margin=new Thickness(23,12,18,20),Content=recent,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
        w.Content=view;
        w.Closed+=(s,e)=>view.Content=null;
        w.ShowDialog();
    }
}
}
