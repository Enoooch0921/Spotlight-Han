import Foundation

enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome, shortcuts, files, sources, tools, ready
    var id: Self { self }
    var title: String {
        switch self {
        case .welcome: return "認識 Han"
        case .shortcuts: return "快捷鍵"
        case .files: return "資料夾"
        case .sources: return "資料來源"
        case .tools: return "小工具"
        case .ready: return "完成"
        }
    }
    var heading: String {
        switch self {
        case .welcome: return "記得什麼，就搜什麼。"
        case .shortcuts: return "一個快捷鍵，隨叫隨到。"
        case .files: return "選擇要搜尋的資料夾"
        case .sources: return "連接常用的 App"
        case .tools: return "搜尋框也能直接算、直接查"
        case .ready: return "一切就緒"
        }
    }
    var subtitle: String {
        switch self {
        case .welcome: return "繁簡、檔名、文件裡的字，都從同一個搜尋框開始。"
        case .shortcuts: return "按一次叫出，再按一次收起。"
        case .files: return "Han 只讀取你選的位置，索引只存在這台 Mac。"
        case .sources: return "點一下即可連接，之後也能在設定裡調整。"
        case .tools: return "不用切換 App，輸入就有答案。"
        case .ready: return "還沒設定的項目，隨時可以回來補上。"
        }
    }
    var symbol: String {
        switch self {
        case .welcome: return "sparkle.magnifyingglass"
        case .shortcuts: return "keyboard"
        case .files: return "folder"
        case .sources: return "square.stack.3d.up"
        case .tools: return "wand.and.stars"
        case .ready: return "checkmark"
        }
    }
    /// Steps the user can skip without losing anything.
    var optional: Bool { self == .files || self == .sources }
}
