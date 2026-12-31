import Foundation

public struct RGB: Hashable, Sendable, CustomStringConvertible {
    public var red, green, blue: UInt8

    public init(_ hex: Int) { red = UInt8(hex >> 16 & 255); green = UInt8(hex >> 8 & 255); blue = UInt8(hex & 255) }

    public var description: String { "#" + [red, green, blue].map { String(format: "%02x", Int($0)) }.joined() }

    public func mixed(_ other: RGB, _ amount: Double) -> RGB {
        func mix(_ a: UInt8, _ b: UInt8) -> Int { Int((Double(a) + (Double(b) - Double(a)) * amount).rounded()) }
        return RGB(mix(red, other.red) << 16 | mix(green, other.green) << 8 | mix(blue, other.blue))
    }

    /// Black or white, whichever reads better there.
    public static func readable(on color: RGB) -> RGB { RGB(0xffffff).contrast(color) >= RGB(0x111111).contrast(color) ? RGB(0xffffff) : RGB(0x111111) }

    func distance(_ other: RGB) -> Int { [(red, other.red), (green, other.green), (blue, other.blue)].reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } }

    private var luminance: Double {
        func linear(_ c: UInt8) -> Double { let s = Double(c) / 255; return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast, 1 to 21.
    public func contrast(_ other: RGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// How the window is laid out. Any theme works with any of them.
public enum Layout: String, Codable, CaseIterable, Sendable {
    /// Tabs along the top, places down the side.
    case umbra
    /// After Eclipse: everything down a tinted side, and one page.
    case eclipse
    /// After Hop: the terminal fills the window, and the rest is in an island at the top.
    case hop

    public var name: String { switch self { case .umbra: "Umbra"; case .eclipse: "Eclipse"; case .hop: "Hop" } }
    public var words: String { switch self { case .umbra: "Tabs on top"; case .eclipse: "Tabs down the side"; case .hop: "An island on top" } }
    public var panelRadius: Int { switch self { case .umbra: 10; case .eclipse: 11; case .hop: 18 } }
    public var controlRadius: Int { switch self { case .umbra: 6; case .eclipse: 8; case .hop: 9 } }
    public var sidebar: Int { switch self { case .umbra: 224; case .eclipse: 250; case .hop: 0 } }
    /// The themes that go with it, dark and light.
    var themes: (dark: String, light: String) { switch self { case .umbra: ("Umbra", "Corona"); case .eclipse: ("Lavender", "Lavender Light"); case .hop: ("Sunset", "Sunset Light") } }
}

/// Sizes both windows share.
public enum Look {
    public static let notes = 336, topBar = 44, gap = 8, paneHeader = 30
    /// Eclipse's sidebar with only its icons, and Hop's island, open.
    public static let rail = 78, island = 560
    /// In Hop, the buttons beside the island have words in a window at least this wide.
    public static let wordyBar = 1040, wordyNext = 240, leastNext = 900
    /// The update's bar shows its steps, and more words, in windows at least this wide. While nothing moves there's room sooner.
    public static let stepsUpdate = 980, wordyUpdate = 1120
    /// In a window shorter than this, the buttons at a sidebar's foot scroll with the rest of it.
    public static let tallSide = 600
    /// Below this much room for terminals, the sidebar gives way to the notes.
    public static let leastTerminal = 420
    /// How far a split you aren't typing in falls into shadow.
    public static let shade = 0.35
}

public struct Theme: Sendable, Identifiable {
    public let name: String
    public let family: String
    public let isDark: Bool
    /// Around the terminal: tabs, sidebar, notes.
    public private(set) var chrome: RGB
    public private(set) var background: RGB
    public private(set) var border: RGB
    public private(set) var text: RGB
    public private(set) var muted: RGB
    public private(set) var accent: RGB
    public let selection: RGB
    /// What an AI does, where the accent is what you do.
    public private(set) var ai: RGB
    public private(set) var warning: RGB
    /// The sixteen colors programs ask for by number.
    public let ansi: [RGB]
    public var id: String { name }
    /// The layout it's shown in, which decides how round things are and what's behind them.
    public private(set) var layout = Layout.umbra

    public func shown(in layout: Layout) -> Theme { var one = self; one.layout = layout; return one }

    /// Behind everything, from the top left to the bottom right: the theme's colors, as strong as words over them allow.
    public var backdrop: [RGB] {
        let (tints, most): ([RGB], Double) = switch layout {
        case .umbra: ([], 0)
        case .eclipse: ([accent.mixed(chrome, 0.15), accent.mixed(chrome, 0.45)], isDark ? 0.42 : 0.4)
        case .hop: ([warning.mixed(accent, 0.35), accent, accent.mixed(ai, 0.6)], isDark ? 0.38 : 0.42)
        }
        guard !tints.isEmpty else { return [chrome] }
        // A pale theme has little room, so its color goes over white instead.
        for base in isDark ? [chrome] : [chrome, RGB(0xffffff)] {
            var amount = most
            while amount > 0.07 {
                let stops = tints.map { base.mixed($0, amount) }
                if stops.allSatisfy({ text.contrast($0) >= 4.6 }) { return stops }
                amount -= 0.02
            }
        }
        return [chrome]
    }

    /// Quiet words on the backdrop.
    public var faint: RGB {
        guard layout != .umbra else { return muted }
        let stops = backdrop
        var fade = 0.28
        while fade > 0 {
            let one = text.mixed(stops[0], fade)
            if stops.allSatisfy({ one.contrast($0) >= 4 }) { return one }
            fade -= 0.04
        }
        return text
    }

    /// Hop's island is black, as if it hung from the edge of the screen, whatever the theme.
    public var island: Theme {
        var one = self
        one.chrome = RGB(0x1d1c1f); one.background = RGB(0x000000); one.border = RGB(0x343236); one.text = RGB(0xf6f4f5); one.muted = RGB(0xa7a2a6)
        one.isIsland = true
        func lit(_ color: RGB) -> RGB { var color = color; while color.contrast(RGB(0)) < 5.5 { color = color.mixed(RGB(0xffffff), 0.12) }; return color }
        one.accent = lit(accent); one.ai = lit(ai); one.warning = lit(warning)
        return one
    }
    private var isIsland = false

    public var onAccent: RGB { Self.on(accent) }
    public var onAI: RGB { Self.on(ai) }
    private static func on(_ color: RGB) -> RGB { .readable(on: color) }
    public var raised: RGB { background.mixed(text, isIsland ? 0.13 : isDark ? 0.07 : 0.04) }

    init(_ name: String, _ family: String, dark: Bool, chrome: Int, background: Int, border: Int, text: Int, muted: Int, accent: Int, selection: Int, ai: Int? = nil,
         colors: [Int], bright: [Int]? = nil, black: Int? = nil, white: Int? = nil) {
        self.name = name
        self.family = family
        isDark = dark
        self.chrome = RGB(chrome)
        self.background = RGB(background)
        self.border = RGB(border)
        self.text = RGB(text)
        self.muted = RGB(muted)
        self.accent = RGB(accent)
        self.selection = RGB(selection)
        warning = RGB(colors[2])
        // Black and white stay dark and light in both kinds of theme, as programs expect; the gray between reads on either.
        let ends = dark ? (RGB(background).mixed(RGB(text), 0.15), RGB(text).mixed(RGB(background), 0.15)) : (RGB(text), RGB(muted).mixed(RGB(background), 0.25))
        let normal = colors.map(RGB.init)
        let strong = bright?.map(RGB.init) ?? normal.map { $0.mixed(RGB(dark ? 0xffffff : 0x000000), 0.18) }
        // Without one of its own, the theme's color least like the accent.
        self.ai = ai.map(RGB.init) ?? [normal[2], normal[4], normal[3]].max { $0.distance(RGB(accent)) < $1.distance(RGB(accent)) }!
        ansi = [black.map(RGB.init) ?? ends.0] + normal + [white.map(RGB.init) ?? ends.1] + [RGB(muted)] + strong + [dark ? RGB(text).mixed(RGB(0xffffff), 0.4) : RGB(text).mixed(RGB(background), 0.45)]
    }

    /// The name a theme has now, for one saved before Loom became Perihelion.
    static func current(_ name: String) -> String { ["Loom Dark": "Perihelion Dark", "Loom Light": "Perihelion Light"][name] ?? name }
    public static func named(_ name: String) -> Theme? { all.first { $0.name == name } }

    /// `colors` are red, green, yellow, blue, magenta, cyan.
    public static let all: [Theme] = [
        // Umbra's own. In a lunar eclipse the edge of Earth's shadow is ozone blue-green and its middle is copper.
        Theme("Umbra", "Umbra", dark: true, chrome: 0x14131f, background: 0x1b1a29, border: 0x302e45, text: 0xe3e2ef, muted: 0x8d8ba8, accent: 0x78d0c5, selection: 0x2c4654, ai: 0xe39a6f,
              colors: [0xf07f7a, 0x9fd08c, 0xecc277, 0x86a8f2, 0xc79be6, 0x78d0c5]),
        Theme("Penumbra", "Umbra", dark: true, chrome: 0x201d2b, background: 0x282536, border: 0x3b3750, text: 0xe4e0ee, muted: 0x928ba8, accent: 0xc3a6ff, selection: 0x463f63,
              colors: [0xf58c9a, 0xa8d5a2, 0xecc98a, 0x9db4f7, 0xd9a5e8, 0x8fd3d1]),
        Theme("Totality", "Umbra", dark: true, chrome: 0x000000, background: 0x000000, border: 0x3a3a3a, text: 0xffffff, muted: 0xa6a6a6, accent: 0xffb84d, selection: 0x3d3d5c,
              colors: [0xff6b6b, 0x6fe08a, 0xffd866, 0x7ab8ff, 0xe29bff, 0x66e5ee]),
        Theme("Corona", "Umbra", dark: false, chrome: 0xe7ebf1, background: 0xf9fbfd, border: 0xcfd7e2, text: 0x1d2433, muted: 0x5d687c, accent: 0x0c6f69, selection: 0xc5e4e2, ai: 0xa94a1f,
              colors: [0xb8323a, 0x36742f, 0x8a6100, 0x2f5fb8, 0x8a3f9c, 0x0c6f69]),
        Theme("Blood Moon", "Umbra", dark: true, chrome: 0x160b0d, background: 0x1f1013, border: 0x3d2227, text: 0xeedcd8, muted: 0x9c7d7b, accent: 0xe5604d, selection: 0x54272b,
              colors: [0xf0685a, 0xa9bf7a, 0xe8b15f, 0x8fa9d6, 0xd68bb0, 0x86bfb5]),

        // For the Eclipse and Hop layouts, after those apps' own colors.
        Theme("Lavender", "Eclipse", dark: true, chrome: 0x131316, background: 0x1b1b1e, border: 0x34343b, text: 0xf2f2f4, muted: 0x9593a3, accent: 0xa99cff, selection: 0x3d3869, ai: 0xf2b066,
              colors: [0xff7a86, 0x86d6a0, 0xf0c66b, 0x86aeff, 0xc9a0ff, 0x74d3dc]),
        Theme("Lavender Light", "Eclipse", dark: false, chrome: 0xf4f3fa, background: 0xffffff, border: 0xdcd9e8, text: 0x1d1d22, muted: 0x666373, accent: 0x6a58d6, selection: 0xddd8fb, ai: 0xa34f12,
              colors: [0xc02742, 0x2a7547, 0x8a5f00, 0x2f5fc4, 0x7d45b8, 0x17727c]),
        Theme("Sunset", "Hop", dark: true, chrome: 0x1a1618, background: 0x141113, border: 0x3b3134, text: 0xf7f1f0, muted: 0xa3928f, accent: 0xff7d57, selection: 0x5a2f2b, ai: 0xf7709c,
              colors: [0xff6b62, 0x9ccf7e, 0xffb454, 0x8db4f5, 0xf08ac0, 0x7accc2]),
        Theme("Sunset Light", "Hop", dark: false, chrome: 0xfbf4f1, background: 0xffffff, border: 0xead9d3, text: 0x2a1c1a, muted: 0x75605b, accent: 0xc2401d, selection: 0xfbd9cd, ai: 0xa92c66,
              colors: [0xbd2a2a, 0x3b7530, 0x955a00, 0x2f63b8, 0xa13a80, 0x15746c]),

        Theme("Perihelion Dark", "Perihelion", dark: true, chrome: 0x0e1222, background: 0x131829, border: 0x252b44, text: 0xdde1ee, muted: 0x7c84a3, accent: 0xe4b65c, selection: 0x2a3462,
              colors: [0xe2786d, 0xa3c98a, 0xe6c46e, 0x82a6ec, 0xd68bc6, 0x7cc4c9]),
        Theme("Perihelion Light", "Perihelion", dark: false, chrome: 0xe8ebf3, background: 0xfafbfd, border: 0xd6dbe8, text: 0x1b2033, muted: 0x636b86, accent: 0x3d4fb5, selection: 0xd6defb,
              colors: [0xb4443a, 0x3e7a39, 0x94680a, 0x2f53b2, 0x9c3f8c, 0x23737c]),

        Theme("Dracula", "Popular", dark: true, chrome: 0x21222c, background: 0x282a36, border: 0x3a3c4e, text: 0xf8f8f2, muted: 0x7f8bb8, accent: 0xbd93f9, selection: 0x44475a,
              colors: [0xff5555, 0x50fa7b, 0xf1fa8c, 0xbd93f9, 0xff79c6, 0x8be9fd], bright: [0xff6e6e, 0x69ff94, 0xffffa5, 0xd6acff, 0xff92df, 0xa4ffff]),
        Theme("Nord", "Popular", dark: true, chrome: 0x272c36, background: 0x2e3440, border: 0x3b4252, text: 0xd8dee9, muted: 0x8792a9, accent: 0x88c0d0, selection: 0x434c5e,
              colors: [0xd0737c, 0xa3be8c, 0xebcb8b, 0x81a1c1, 0xb48ead, 0x88c0d0]),
        Theme("Tokyo Night", "Popular", dark: true, chrome: 0x16161e, background: 0x1a1b26, border: 0x292e42, text: 0xc0caf5, muted: 0x737aa2, accent: 0x7aa2f7, selection: 0x283457,
              colors: [0xf7768e, 0x9ece6a, 0xe0af68, 0x7aa2f7, 0xbb9af7, 0x7dcfff]),
        Theme("Catppuccin Mocha", "Popular", dark: true, chrome: 0x181825, background: 0x1e1e2e, border: 0x313244, text: 0xcdd6f4, muted: 0x7f849c, accent: 0xcba6f7, selection: 0x45475a,
              colors: [0xf38ba8, 0xa6e3a1, 0xf9e2af, 0x89b4fa, 0xf5c2e7, 0x94e2d5]),
        Theme("One Dark", "Popular", dark: true, chrome: 0x21252b, background: 0x282c34, border: 0x3a3f4b, text: 0xabb2bf, muted: 0x7f848e, accent: 0x528bff, selection: 0x3e4451,
              colors: [0xe06c75, 0x98c379, 0xe5c07b, 0x61afef, 0xc678dd, 0x56b6c2]),
        Theme("Gruvbox", "Popular", dark: true, chrome: 0x1d2021, background: 0x282828, border: 0x3c3836, text: 0xebdbb2, muted: 0x928374, accent: 0xd79921, selection: 0x504945,
              colors: [0xfb4934, 0xb8bb26, 0xfabd2f, 0x83a598, 0xd3869b, 0x8ec07c]),
        Theme("Monokai", "Popular", dark: true, chrome: 0x1e1f1c, background: 0x272822, border: 0x3e3d32, text: 0xf8f8f2, muted: 0x90908a, accent: 0x66d9ef, selection: 0x49483e,
              colors: [0xf94f86, 0xa6e22e, 0xe6db74, 0x6aa9f0, 0xae81ff, 0x66d9ef]),
        Theme("GitHub Dark", "Popular", dark: true, chrome: 0x010409, background: 0x0d1117, border: 0x30363d, text: 0xe6edf3, muted: 0x7d8590, accent: 0x2f81f7, selection: 0x1d3b66,
              colors: [0xff7b72, 0x3fb950, 0xd29922, 0x58a6ff, 0xbc8cff, 0x39c5cf]),
        Theme("GitHub Light", "Popular", dark: false, chrome: 0xf6f8fa, background: 0xffffff, border: 0xd0d7de, text: 0x1f2328, muted: 0x656d76, accent: 0x0969da, selection: 0xcce4ff,
              colors: [0xcf222e, 0x116329, 0x7d4e00, 0x0969da, 0x8250df, 0x1b7c83]),
        Theme("Catppuccin Latte", "Popular", dark: false, chrome: 0xe6e9ef, background: 0xeff1f5, border: 0xccd0da, text: 0x4c4f69, muted: 0x6c6f85, accent: 0x8839ef, selection: 0xccd0da,
              colors: [0xd20f39, 0x2f7d1f, 0x9a5f0a, 0x1e66f5, 0x8839ef, 0x12747a]),
        Theme("Solarized Dark", "Popular", dark: true, chrome: 0x00212b, background: 0x002b36, border: 0x0b3a46, text: 0x9fb0b0, muted: 0x6f888f, accent: 0x268bd2, selection: 0x0f4a59,
              colors: [0xe5534f, 0x9aaf00, 0xc79a0a, 0x3d9be0, 0xe0569a, 0x2fb0a6]),
        Theme("Solarized Light", "Popular", dark: false, chrome: 0xeee8d5, background: 0xfdf6e3, border: 0xddd6c1, text: 0x4f646b, muted: 0x6f8085, accent: 0x1f74b0, selection: 0xe4dcc4,
              colors: [0xc92a27, 0x5f6e00, 0x8a6800, 0x1f74b0, 0xb92c70, 0x1d7a73]),
    ]
}
