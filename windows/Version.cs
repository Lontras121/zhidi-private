using System.Reflection;

[assembly: AssemblyTitle("直递")]
[assembly: AssemblyProduct("直递")]
[assembly: AssemblyVersion("1.1.0.0")]
[assembly: AssemblyFileVersion("1.1.0.0")]

namespace Zhidi {
public partial class MainWindow {
    static string VersionLabel { get { return typeof(MainWindow).Assembly.GetName().Version.ToString(3); } }
}
}
