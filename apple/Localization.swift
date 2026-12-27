import SwiftUI

func zhidiLocale(_ language:String)->Locale {
    Locale(identifier: language=="en" ? "en" : language=="zh" ? "zh-Hans" : Locale.current.identifier)
}

struct LanguageMenu:View {
    @AppStorage("zhidi.language") private var language="system"
    var body:some View {
        Menu {
            Button("跟随系统") { language="system" }
            Button("中文") { language="zh" }
            Button("English") { language="en" }
        } label: { Label("语言",systemImage:"globe") }
    }
}
