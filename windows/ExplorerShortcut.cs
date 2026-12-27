using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Interop;

namespace Zhidi {
sealed class Shortcut {
    public readonly string Label;
    public bool Enabled { get { return Label!="关闭"; } }
    public uint Modifiers { get {
        uint value=0;
        string[] parts=Label.Split(new[]{'+'},StringSplitOptions.RemoveEmptyEntries);
        foreach(var raw in parts.Take(parts.Length-1)) {
            var part=raw.Trim().ToLowerInvariant();
            if(part=="ctrl"||part=="control") value|=2u;
            else if(part=="alt") value|=1u;
            else if(part=="shift") value|=4u;
            else throw new ArgumentException("快捷键修饰键不支持");
        }
        return value;
    } }
    public uint VirtualKey {
        get {
            string key=Label.Split(new[]{'+'},StringSplitOptions.RemoveEmptyEntries).Last().Trim().ToUpperInvariant();
            if(key.Length==1 && ((key[0]>='A'&&key[0]<='Z')||(key[0]>='0'&&key[0]<='9'))) return key[0];
            uint fn;
            if(key.StartsWith("F") && UInt32.TryParse(key.Substring(1),out fn) && fn>=1 && fn<=24) return 111+fn;
            throw new ArgumentException("快捷键按键不支持");
        }
    }
    public Shortcut(string value="F1") {
        string label=value.Trim().Replace(" ","");
        if(label.Length==0) label="F1";
        if(label=="关闭") { Label=label; return; }
        var parts=label.Split(new[]{'+'},StringSplitOptions.RemoveEmptyEntries);
        if(parts.Length>3) throw new ArgumentException("快捷键最多包含三个修饰键");
        var key=parts.Last().ToUpperInvariant();
        var modifiers=parts.Take(parts.Length-1).Select(x=>x.ToUpperInvariant()).Distinct().ToArray();
        if(modifiers.Any(x=>x!="CTRL"&&x!="CONTROL"&&x!="ALT"&&x!="SHIFT") ||
           modifiers.Length!=parts.Length-1) throw new ArgumentException("请使用 Ctrl、Alt 或 Shift");
        Label=String.Join(" + ",modifiers.Select(x=>x=="CONTROL"?"Ctrl":x.Substring(0,1)+x.Substring(1).ToLowerInvariant()).Concat(new[]{key}));
        if(Label!="关闭") { uint modifiersValue=Modifiers; uint virtualKeyValue=VirtualKey; }
    }
}

// Only register the chosen key while a File Explorer window is in the foreground.
sealed class ExplorerShortcut : IDisposable {
    const int Id=3061, HotkeyMessage=0x0312, ForegroundEvent=3;
    readonly HwndSource source;
    readonly Action<string[]> send;
    readonly Action conflict;
    readonly WindowEvent foreground;
    readonly IntPtr subscription;
    Shortcut shortcut;
    bool registered, warned;

    public ExplorerShortcut(Window owner, Shortcut command, Action<string[]> send, Action conflict) {
        this.send=send;
        this.conflict=conflict;
        source=HwndSource.FromHwnd(new WindowInteropHelper(owner).EnsureHandle());
        source.AddHook(OnMessage);
        foreground=(hook,evt,hwnd,obj,child,thread,time)=>Refresh();
        subscription=SetWinEventHook(ForegroundEvent,ForegroundEvent,IntPtr.Zero,foreground,0,0,0);
        Set(command);
    }
    public void Set(Shortcut command) {
        Unregister();
        warned=false;
        shortcut=command;
        Refresh();
    }
    void Refresh() {
        if (shortcut==null || !shortcut.Enabled || subscription==IntPtr.Zero || !IsExplorer(GetForegroundWindow())) {
            Unregister();
            return;
        }
        if (registered) return;
        registered=RegisterHotKey(source.Handle,Id,shortcut.Modifiers|0x4000,shortcut.VirtualKey);
        if (!registered && !warned) { warned=true; conflict(); }
    }
    static bool IsExplorer(IntPtr hwnd) {
        var name=new StringBuilder(64);
        GetClassName(hwnd,name,name.Capacity);
        return name.ToString()=="CabinetWClass" || name.ToString()=="ExploreWClass";
    }
    IntPtr OnMessage(IntPtr hwnd,int msg,IntPtr wParam,IntPtr lParam,ref bool handled) {
        if (msg!=HotkeyMessage || wParam.ToInt32()!=Id || !registered) return IntPtr.Zero;
        var window=GetForegroundWindow();
        if (!IsExplorer(window)) return IntPtr.Zero;
        handled=true;
        try {
            string[] files=Selection(window);
            if (window==GetForegroundWindow()) send(files);
        } catch (COMException) { send(null); }
          catch (Microsoft.CSharp.RuntimeBinder.RuntimeBinderException) { send(null); }
        return IntPtr.Zero;
    }

    // Tabs can share one top-level HWND. Never take the selection from a hidden tab.
    static string[] Selection(IntPtr hwnd) {
        dynamic shell=Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application"));
        dynamic windows=shell.Windows();
        try {
            int count=windows.Count;
            var candidates=new List<object>();
            for (int i=0;i<count;i++) {
                dynamic item=windows.Item(i);
                try {
                    if (item!=null && new IntPtr((long)item.HWND)==hwnd) candidates.Add(item);
                } catch (COMException) { }
            }
            dynamic active=null;
            var topTab=FindWindowEx(hwnd,IntPtr.Zero,"ShellTabWindowClass",null);
            foreach (object item in candidates) {
                if (candidates.Count>1 && !ActiveTab(item,topTab)) continue;
                if (active!=null) return null;
                active=item;
            }
            if (active==null) return null;
            dynamic selected=active.Document.SelectedItems();
            var files=new List<string>();
            int n=selected.Count;
            for (int i=0;i<n;i++) {
                dynamic item=selected.Item(i);
                string path=item.Path;
                if (!item.IsFileSystem || !File.Exists(path)) return null;
                files.Add(path);
            }
            return files.ToArray();
        } finally {
            Marshal.ReleaseComObject(windows);
            Marshal.ReleaseComObject(shell);
        }
    }
    static bool ActiveTab(object item,IntPtr topTab) {
        var provider=item as IServiceProvider;
        var top=new Guid("4C96BE40-915C-11CF-99D3-00AA004AE837");
        var iid=new Guid("000214E2-0000-0000-C000-000000000046");
        IBrowserWindow view;
        IntPtr handle;
        if (provider==null || provider.QueryService(ref top,ref iid,out view)!=0 || view==null) return false;
        if (view.GetWindow(out handle)!=0 || handle==IntPtr.Zero) return false;
        return handle==topTab && IsWindowVisible(handle);
    }
    void Unregister() {
        if (registered) UnregisterHotKey(source.Handle,Id);
        registered=false;
    }
    public void Dispose() {
        if (subscription!=IntPtr.Zero) UnhookWinEvent(subscription);
        Unregister();
        source.RemoveHook(OnMessage);
    }

    [ComImport,Guid("6D5140C1-7436-11CE-8034-00AA006009FA"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IServiceProvider {
        [PreserveSig] int QueryService(ref Guid service,ref Guid iid,[MarshalAs(UnmanagedType.Interface)] out IBrowserWindow browser);
    }
    [ComImport,Guid("000214E2-0000-0000-C000-000000000046"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IBrowserWindow { [PreserveSig] int GetWindow(out IntPtr handle); }

    delegate void WindowEvent(IntPtr hook,uint evt,IntPtr hwnd,int obj,int child,uint thread,uint time);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint min,uint max,IntPtr module,WindowEvent callback,uint process,uint thread,uint flags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr hook);
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hwnd,int id,uint mods,uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hwnd,int id);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr hwnd,IntPtr after,string cls,string title);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd,StringBuilder sb,int max);
}
}
