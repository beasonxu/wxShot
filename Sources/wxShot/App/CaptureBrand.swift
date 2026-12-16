import Foundation

enum CaptureBrand {
    static let name = "Beason Capture"
    static var settingsTitle: String { "\(name) · \(L10n.settings)" }
    static let website = URL(string: "https://capture.beasonapps.com/")!
    static let chineseWebsite = website.appendingPathComponent("zh", isDirectory: true)
    static var preferredWebsite: URL {
        let language = L10n.lang
        return language == .zh || language == .zhTW ? chineseWebsite : website
    }
    static var help: URL {
        var value = URLComponents(url: preferredWebsite, resolvingAgainstBaseURL: false)!
        value.fragment = "help"
        return value.url!
    }
    static let source = URL(string: "https://github.com/beasonxu/wxShot/tree/beason/adb-capture")!
    static let releases = URL(string: "https://github.com/beasonxu/wxShot/releases")!
}
