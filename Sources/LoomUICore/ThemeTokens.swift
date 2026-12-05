import Foundation

public enum LoomThemeTokens {
    public static let fonts: [String: (CGFloat, String)] = [
        "largeTitle": (26, "bold"), "title": (20, "semibold"), "title2": (17, "semibold"), "headline": (15, "semibold"),
        "body": (13, "regular"), "callout": (12, "regular"), "subheadline": (12, "regular"), "caption": (11, "regular"), "footnote": (10, "regular"),
    ]

    public static let light: [String: (rgb: UInt32, alpha: CGFloat)] = [
        "text": (0x000000, 1), "secondary": (0x8e8e93, 1), "muted": (0x6e6e73, 1), "accent": (0x2481cc, 1), "accentText": (0xffffff, 1),
        "background": (0xffffff, 1), "groupedBackground": (0xf4f4f5, 1), "surface": (0xf4f4f5, 1), "card": (0xffffff, 1), "separator": (0xe3e3e8, 1),
        "red": (0xff3b30, 1), "green": (0x34c759, 1), "orange": (0xff9500, 1), "blue": (0x007aff, 1), "yellow": (0xffcc00, 1),
        "purple": (0xaf52de, 1), "pink": (0xff2d55, 1), "gray": (0x8e8e93, 1), "teal": (0x30b0c7, 1), "indigo": (0x5856d6, 1),
        "white": (0xffffff, 1), "black": (0x000000, 1), "clear": (0, 0), "track": (0xe5e5ea, 1), "overlay": (0x000000, 0.4),
    ]

    public static let dark: [String: (rgb: UInt32, alpha: CGFloat)] = [
        "text": (0xffffff, 1), "secondary": (0x8e8e93, 1), "muted": (0x98989d, 1), "accent": (0x3e88f7, 1), "accentText": (0xffffff, 1),
        "background": (0x1c1c1e, 1), "groupedBackground": (0x1c1c1e, 1), "surface": (0x2c2c2e, 1), "card": (0x242426, 1), "separator": (0x3a3a3c, 1),
        "red": (0xff453a, 1), "green": (0x30d158, 1), "orange": (0xff9f0a, 1), "blue": (0x0a84ff, 1), "yellow": (0xffd60a, 1),
        "purple": (0xbf5af2, 1), "pink": (0xff375f, 1), "gray": (0x8e8e93, 1), "teal": (0x40c8e0, 1), "indigo": (0x5e5ce6, 1),
        "white": (0xffffff, 1), "black": (0x000000, 1), "clear": (0, 0), "track": (0x3a3a3c, 1), "overlay": (0x000000, 0.6),
    ]
}
