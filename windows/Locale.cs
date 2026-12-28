using System;

namespace Zhidi {
static class L {
    public static string Code = "zh";
    public static bool En { get { return Code == "en"; } }
    public static void Set(string code) {
        Code = String.Equals(code, "en", StringComparison.OrdinalIgnoreCase) ? "en" : "zh";
    }
    public static string T(string zh, string en) {
        return En ? en : zh;
    }
}
}
