import SwiftUI

/// Icons and accent tints for the 21 wav.pub categories. The symbols follow the
/// glyphs used on the desktop site (newspaper, chip, briefcase, palette, …).
struct CategoryVisual {
    let icon: String
    let foreground: Color
    let background: Color

    static func forCode(_ code: String) -> CategoryVisual {
        let icon: String
        let paletteIndex: Int
        switch code {
        case "CN01": icon = "newspaper"; paletteIndex = 0
        case "CN02": icon = "chart.line.uptrend.xyaxis"; paletteIndex = 1
        case "CN03": icon = "cpu"; paletteIndex = 3
        case "CN04": icon = "briefcase"; paletteIndex = 1
        case "CN05": icon = "person.2"; paletteIndex = 2
        case "CN06": icon = "doc.text"; paletteIndex = 0
        case "CN07": icon = "book"; paletteIndex = 0
        case "CN08": icon = "paintpalette"; paletteIndex = 0
        case "CN09": icon = "film"; paletteIndex = 2
        case "CN10": icon = "music.note"; paletteIndex = 0
        case "CN11": icon = "gamecontroller"; paletteIndex = 3
        case "CN12": icon = "atom"; paletteIndex = 1
        case "CN13": icon = "waveform.path.ecg"; paletteIndex = 1
        case "CN14": icon = "sun.max"; paletteIndex = 2
        case "CN15": icon = "heart"; paletteIndex = 2
        case "CN16": icon = "graduationcap"; paletteIndex = 2
        case "CN17": icon = "cup.and.saucer"; paletteIndex = 1
        case "CN18": icon = "mappin.and.ellipse"; paletteIndex = 2
        case "CN19": icon = "mic"; paletteIndex = 0
        case "CN20": icon = "globe.americas"; paletteIndex = 1
        case "CN21": icon = "car"; paletteIndex = 3
        default: icon = "square.grid.2x2"; paletteIndex = 0
        }
        switch paletteIndex {
        case 1: return CategoryVisual(icon: icon, foreground: Color.wpSuccess, background: Color.wpSuccessBg)
        case 2: return CategoryVisual(icon: icon, foreground: Color.wpWarning, background: Color.wpWarnBg)
        case 3: return CategoryVisual(icon: icon, foreground: Color.wpInfoBlue, background: Color.wpInfoBg)
        default: return CategoryVisual(icon: icon, foreground: .wpPurple, background: .wpPurpleLight)
        }
    }
}

extension PodcastCategory {
    var visual: CategoryVisual { CategoryVisual.forCode(code) }
}

struct CategoryIconBadge: View {
    let code: String
    var size: CGFloat = 36

    var body: some View {
        let visual = CategoryVisual.forCode(code)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(visual.background)
            Image(systemName: visual.icon)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(visual.foreground)
                .symbolRenderingMode(.monochrome)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
