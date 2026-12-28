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
    string pinned="", customRelay="";

    void EnableQuickSend() {
        try {
            if (File.Exists(preferences)) {
                var options=json.Deserialize<Dictionary<string,string>>(File.ReadAllText(preferences));
                if (options.ContainsKey("key")) shortcut=new Shortcut(options["key"]);
                if (options.ContainsKey("target")) pinned=options["target"] ?? "";
                if (options.ContainsKey("autoUpdate")) autoUpdate=String.Equals(options["autoUpdate"],"True",StringComparison.OrdinalIgnoreCase);
                if (options.ContainsKey("language")) L.Set(options["language"]);
                if (options.ContainsKey("relay")) customRelay=(options["relay"] ?? "").Trim();
            }
        } catch (Exception) { message.Text=L.T("快捷设置读取失败，已恢复默认键","Could not load preferences; restored defaults"); }
        hotkey=new ExplorerShortcut(this,shortcut,QuickSend,()=>Notify(L.T("快捷键已被占用，请在设置中更换。","Shortcut is already in use; change it in Settings.")));
        ApplyLanguage();
        if (customRelay.Length>0) Post(new {cmd="relay",url=customRelay});
    }
    void SaveQuick(Shortcut key,string target) {
        Directory.CreateDirectory(Path.GetDirectoryName(preferences));
        File.WriteAllText(preferences,json.Serialize(new {key=key.Label,target=target,autoUpdate=autoUpdate.ToString(),language=L.Code,relay=customRelay}));
        shortcut=key;
        pinned=target;
        if (hotkey!=null) hotkey.Set(key);
        ApplyLanguage();
        Post(new {cmd="relay",url=customRelay});
    }
    string QuickTarget() {
        if (pinned.Length>0) return peerNames.ContainsKey(pinned) ? pinned : null;
        return computers.Count==1 ? computers.First() : null;
    }
    void RefreshQuickHint() {
        var id=QuickTarget();
        keyLabel.Text=shortcut.Label;
        keyHint.Text=!shortcut.Enabled ? L.T("快捷键已关","Shortcut off") : id==null ? L.T("快速发送","Quick send") : L.T("发给 ","Send to ")+DisplayName(id);
        Part<Button>("Quick").ToolTip=id!=null && shortcut.Enabled
            ? L.T("在文件资源管理器中按 "+shortcut.Label+" 直接发给 "+DisplayName(id),"Press "+shortcut.Label+" in Explorer to send to "+DisplayName(id))
            : L.T("设置快速发送","Configure quick send");
    }
    void Notify(string text) {
        message.Text=text;
        if (tray!=null && !IsActive) tray.ShowBalloonTip(2300,L.T("直递","Zhidi"),text,F.ToolTipIcon.Info);
    }
    void QuickSend(string[] files) {
        if (files==null) { Notify(L.T("请在当前文件夹选择文件，文件夹可先打包。","Select files in the current folder (zip folders first).")); return; }
        if (files.Length==0) { Notify(L.T("先选中文件，再按 "+shortcut.Label+"。","Select files first, then press "+shortcut.Label+".")); return; }
        var id=QuickTarget();
        if (id!=null) { Deliver(id,files); return; }
        Accept(new[]{"--pick"}.Concat(files).ToArray());
        message.Text=peerNames.Count==0 ? L.T("先添加一台设备，已保留所选文件。","Add a device first; selected files are kept.")
                                        : L.T("请在设置中指定快速发送的目标设备。","Choose a quick-send target in Settings.");
    }
    void Deliver(string id,string[] files) {
        if (!peerNames.ContainsKey(id)) { Notify(L.T("该设备已取消配对","This device is no longer paired")); return; }
        bool queued=busy;
        Accept(new[]{"--send",id}.Concat(files).ToArray());
        if (queued) Notify(L.T("已排队，完成当前传输后发给 ","Queued; will send next to ")+DisplayName(id));
    }
    Button Choice(string name, IList<string> options, int current, Action<int> chooseValue) {
        if (current < 0 || current >= options.Count) current = 0;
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
        var w=Dialog(L.T("设置","Settings"),456,576);
        var panel=new StackPanel { Margin=new Thickness(24,20,24,16) };
        w.MaxHeight=SystemParameters.WorkArea.Height-20;
        w.Content=new ScrollViewer { Content=panel,VerticalScrollBarVisibility=ScrollBarVisibility.Auto };
        Append(panel,LabelText(L.T("快速发送","Quick send"),22,Ink,true));
        var intro=LabelText(L.T("在文件资源管理器选中文件，按快捷键直接发出。","Select files in File Explorer and press the shortcut to send immediately."),13,Muted);
        intro.TextWrapping=TextWrapping.Wrap;
        Append(panel,intro,6);
        var block=Card("#FFFFFF",15,6);
        var options=new StackPanel();
        block.Child=options;
        string key=shortcut.Label, target=pinned, chosenLang=L.Code;
        var ids=new List<string>{""};
        var names=new List<string>{L.T("自动 · 仅一台电脑时直发","Auto · send when only one PC is paired")};
        foreach(var id in peerNames.Keys) { ids.Add(id); names.Add(DisplayName(id)); }
        if(pinned.Length>0 && !peerNames.ContainsKey(pinned)) { ids.Add(pinned); names.Add(L.T("已移除，请重新选择","Removed, choose again")); }
        var shortcutRow=new DockPanel { Margin=new Thickness(0,0,0,2) };
        var shortcutLabel=LabelText(L.T("快捷键","Shortcut"),14,Ink,true);
        DockTo(shortcutRow,shortcutLabel,Dock.Left);
        var shortcutBox=new TextBox { Text=key, Width=160, Height=34, FontSize=14, Padding=new Thickness(10,5,10,5),
            HorizontalContentAlignment=HorizontalAlignment.Center, ToolTip=L.T("例如 F1、Ctrl+1、Alt+S，填写“关闭”可停用","e.g. F1, Ctrl+1, Alt+S; type \"关闭\" to disable") };
        DockTo(shortcutRow,shortcutBox,Dock.Right);
        options.Children.Add(shortcutRow);
        var shortcutNote=LabelText(L.T("支持 F1–F24、字母和数字，可加 Ctrl、Alt、Shift。","Supports F1–F24, letters, digits, plus Ctrl/Alt/Shift."),12,Muted);
        shortcutNote.Margin=new Thickness(0,2,0,12);
        options.Children.Add(shortcutNote);
        options.Children.Add(new Border {Height=1,Margin=new Thickness(12,0,12,0),Background=Brush("#ECEEF2")});
        options.Children.Add(Choice(L.T("接收设备","Target device"),names,ids.IndexOf(pinned),i=>target=ids[i]));
        options.Children.Add(new Border {Height=1,Margin=new Thickness(12,0,12,0),Background=Brush("#ECEEF2")});
        var langCodes=new[]{"zh","en"};
        var langLabels=new[]{"中文","English"};
        options.Children.Add(Choice(L.T("语言 / Language","Language"),langLabels,L.En ? 1 : 0,i=>chosenLang=langCodes[i]));
        options.Children.Add(new Border {Height=1,Margin=new Thickness(12,0,12,0),Background=Brush("#ECEEF2")});
        var relayPanel=new StackPanel { Margin=new Thickness(13,10,13,10) };
        relayPanel.Children.Add(LabelText(L.T("自定义中继（可选）","Custom relay (optional)"),14,Ink,true));
        var relayBox=new TextBox { Text=customRelay, Height=32, FontSize=13, Padding=new Thickness(8,5,8,5), Margin=new Thickness(0,6,0,0),
            ToolTip=L.T("如 https://relay.example.com，留空使用公共中继，不可达时自动回退","e.g. https://relay.example.com; leave blank for default, auto-falls back if unreachable") };
        relayPanel.Children.Add(relayBox);
        var relayNote=LabelText(L.T("留空默认公共中继；填写自建地址后若不可达自动回退。","Blank uses default relay; auto-falls back if custom relay is unreachable."),11,Muted);
        relayNote.Margin=new Thickness(0,4,0,0);
        relayNote.TextWrapping=TextWrapping.Wrap;
        relayPanel.Children.Add(relayNote);
        options.Children.Add(relayPanel);
        Append(panel,block,16);
        var note=LabelText(L.T("选定目标后，发送前不再询问。其他应用的按键保持原样。","Once set, files send directly without prompting. Other apps keep their shortcuts."),12,Muted);
        note.TextWrapping=TextWrapping.Wrap;
        note.LineHeight=18;
        Append(panel,note,9);
        var updates=new CheckBox { Content=L.T("启动时自动检查并安装更新","Automatically check and install updates on startup"), IsChecked=autoUpdate, FontSize=13, Foreground=Brush(Muted), Margin=new Thickness(0,0,0,2) };
        Append(panel,updates,8);
        var line=new DockPanel();
        DockTo(line,ActionButton(L.T("修改名称","Rename"),Rename),Dock.Right);
        var title=LabelText(nickname,14,Ink,true);
        line.Children.Add(title);
        w.Activated+=(s,e)=>title.Text=nickname;
        Append(panel,line,17);
        var update=new DockPanel();
        DockTo(update,ActionButton(L.T("查看新版","Check releases"),()=>Process.Start(Latest)),Dock.Right);
        update.Children.Add(LabelText(L.T("直递   ","Zhidi   ")+VersionLabel,13,Muted));
        Append(panel,update,8);
        var save=ActionButton(L.T("完成","Done"),()=>{
            try {
                string r = relayBox.Text.Trim();
                if (r.Length > 0 && !r.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
                    throw new ArgumentException(L.T("自定义中继需以 https:// 开头", "Custom relay must start with https://"));
                customRelay = r;
                autoUpdate=updates.IsChecked==true; L.Set(chosenLang); SaveQuick(new Shortcut(shortcutBox.Text),target); w.Close();
            }
            catch (ArgumentException ex) { Notify(ex.Message); shortcutBox.Focus(); shortcutBox.SelectAll(); }
        },true);
        save.IsDefault=true;
        Append(panel,save,18);
        w.ShowDialog();
    }
    void OpenHistory() {
        var w=Dialog(L.T("本次收发","Recent transfers"),500,484);
        var view=new ScrollViewer {Margin=new Thickness(23,12,18,20),Content=recent,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
        w.Content=view;
        w.Closed+=(s,e)=>view.Content=null;
        w.ShowDialog();
    }
}
}
