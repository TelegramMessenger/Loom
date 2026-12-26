import Foundation

extension LoomGallery {


    public static func developerString(_ key: String, locale: Locale?) -> String? {
        guard key == "LoomDemo.Tools.Localized" else { return nil }
        switch locale?.identifier.prefix(2) {
        case "ar": return "مرحبًا بك في لوم"
        case "de": return "Willkommen in Loom"
        default: return "Welcome to Loom"
        }
    }

}
