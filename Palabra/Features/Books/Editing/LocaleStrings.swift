import Foundation

extension Locale {
    /// A string of the app's own language, for UIKit text that SwiftUI's `locale` does not reach (menus and labels the
    /// editor builds itself). English keys are the strings themselves, as in `Localizable.strings`.
    func appString(_ key: String) -> String {
        guard language.languageCode?.identifier == "ar",
              let path = Bundle.main.path(forResource: "ar", ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}
