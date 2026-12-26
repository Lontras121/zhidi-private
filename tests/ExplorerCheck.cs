using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows.Threading;

namespace Zhidi {
public partial class MainWindow {
    int ExplorerTest(string tmp,MainWindow receiver) {
        var drop=Directory.CreateDirectory(Path.Combine(tmp,"Explorer")).FullName;
        var file=Path.Combine(drop,"Zhidi-test.txt");
        File.WriteAllText(file,"hotkey-test");
        string check=Path.Combine(tmp,"a",Path.GetFileName(file));
        var events=Path.Combine(tmp,"result.txt");
        using(var key=new ExplorerShortcut(this,new Shortcut(), files=>{
            string result=files==null ? "invalid" : "selected "+files.Length;
            if(files!=null && files.Length==1 && String.Equals(files[0],file,StringComparison.OrdinalIgnoreCase)) {
                result="matched";
                QuickSend(files);
            }
            File.AppendAllText(events,result+Environment.NewLine);
        },()=>File.AppendAllText(events,"unavailable\n"))) {
            Console.WriteLine("Ready for File Explorer test");
            var timer=Stopwatch.StartNew();
            while ((!File.Exists(check) || busy) && timer.Elapsed.TotalSeconds<190) {
                Dispatcher.CurrentDispatcher.Invoke(new Action(delegate {}),DispatcherPriority.Background);
                Thread.Sleep(40);
            }
        }
        AssertUI(File.Exists(check) && File.ReadAllText(check)=="hotkey-test","Explorer hotkey failed");
        Console.WriteLine("F1 selected and delivered the exact synthetic test file.");
        return 0;
    }
}
}
