import SwiftUI
import UIKit
import CoreImage

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b, a: Double
        switch cleaned.count {
        case 6:
            r = Double((value & 0xFF0000) >> 16) / 255
            g = Double((value & 0x00FF00) >> 8) / 255
            b = Double(value & 0x0000FF) / 255
            a = 1
        case 8:
            r = Double((value & 0xFF000000) >> 24) / 255
            g = Double((value & 0x00FF0000) >> 16) / 255
            b = Double((value & 0x0000FF00) >> 8) / 255
            a = Double(value & 0x000000FF) / 255
        default:
            r = 0.37; g = 0.31; b = 0.63; a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// Builds a colour that resolves differently in light and dark appearance.
    init(light: String, dark: String) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    // Brand + adaptive surfaces/text. Light values keep the original wav.pub palette.
    static let wpPurple = Color(light: "#5e4ea0", dark: "#8874dc")
    static let wpPurpleDeep = Color(light: "#3f3378", dark: "#d6caff")
    static let wpPurpleLight = Color(light: "#f1f3ff", dark: "#25213a")
    static let wpLavender = Color(light: "#e7e4fa", dark: "#342e50")
    static let wpInk = Color(light: "#23252f", dark: "#f4f2fb")
    static let wpBody = Color(light: "#484a5e", dark: "#c9c4da")
    static let wpMuted = Color(light: "#6d6f80", dark: "#a39db8")
    static let wpFaint = Color(light: "#9a9ca8", dark: "#7f7998")
    static let wpBorder = Color(light: "#e8e8f2", dark: "#342f4a")
    static let wpBackground = Color(light: "#fbfbfe", dark: "#0f0e17")
    static let wpCard = Color(light: "#ffffff", dark: "#1a1826")
    static let wpChip = Color(light: "#f3f4f8", dark: "#29253a")
    static let wpShadow = Color(light: "#0f0b2e", dark: "#000000").opacity(0.07)
    static let wpWarm = Color(light: "#f7981d", dark: "#ffb45c")

    // Status colours and their tinted backgrounds.
    static let wpSuccess = Color(light: "#1b7a4b", dark: "#6fd3a0")
    static let wpSuccessBg = Color(light: "#e6f7ef", dark: "#143329")
    static let wpWarning = Color(light: "#b45309", dark: "#ffc46b")
    static let wpWarnBg = Color(light: "#fff3df", dark: "#3b2a13")
    static let wpWarnBgSoft = Color(light: "#fff7e6", dark: "#33250f")
    static let wpDanger = Color(light: "#b42318", dark: "#ff8a80")
    static let wpDangerBg = Color(light: "#fdecea", dark: "#3b1917")
    static let wpInfoBlue = Color(light: "#2563c9", dark: "#8ab8ff")
    static let wpInfoBg = Color(light: "#e8f2ff", dark: "#182b45")
}

private extension UIColor {
    convenience init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b, a: Double
        switch cleaned.count {
        case 6:
            r = Double((value & 0xFF0000) >> 16) / 255
            g = Double((value & 0x00FF00) >> 8) / 255
            b = Double(value & 0x0000FF) / 255
            a = 1
        case 8:
            r = Double((value & 0xFF000000) >> 24) / 255
            g = Double((value & 0x00FF0000) >> 16) / 255
            b = Double((value & 0x0000FF00) >> 8) / 255
            a = Double(value & 0x000000FF) / 255
        default:
            r = 0.37; g = 0.31; b = 0.63; a = 1
        }
        self.init(red: r, green: g, blue: b, alpha: a)
    }
}

extension View {
    func wpCard(padding: CGFloat = 16, radius: CGFloat = 20, fill: Color = .wpCard) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill)
                    .shadow(color: Color.wpShadow, radius: 14, x: 0, y: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.wpBorder.opacity(0.8), lineWidth: 0.8)
            )
    }
}

func coverURL(_ raw: String?, width: Int) -> URL? {
    guard let raw, !raw.isEmpty else { return nil }
    guard var components = URLComponents(string: raw) else { return nil }
    if let host = components.host, host.contains("media-one.wavpub.com") {
        let existing = components.percentEncodedQuery ?? ""
        let processor = "x-oss-process=image/resize,m_lfit,w_\(width),h_\(width)/format,webp"
        components.percentEncodedQuery = existing.isEmpty ? processor : "\(existing)&\(processor)"
    }
    return components.url
}

@MainActor
final class CoverImageCache {
    static let shared = CoverImageCache()
    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    private init() {
        cache.countLimit = 300
        cache.totalCostLimit = 96 * 1024 * 1024
    }

    private static func key(_ url: URL, _ pixel: Int) -> String {
        "\(url.absoluteString)#\(pixel)"
    }

    func cached(_ url: URL, pixel: Int) -> UIImage? {
        cache.object(forKey: Self.key(url, pixel) as NSString)
    }

    func cachedBlurredBackdrop(for url: URL, pixel: Int = 128) -> UIImage? {
        cache.object(forKey: (Self.key(url, pixel) + "#blur") as NSString)
    }

    func image(for url: URL, pixel: Int) async -> UIImage? {
        let key = Self.key(url, pixel)
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if let running = inFlight[key] { return await running.value }
        let task = Task<UIImage?, Never>.detached(priority: .utility) {
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            return Self.downsample(data: data, maxPixel: pixel)
        }
        inFlight[key] = task
        let loaded = await task.value
        inFlight[key] = nil
        if let loaded {
            let cost = Int(loaded.size.width * loaded.scale * loaded.size.height * loaded.scale * 4)
            cache.setObject(loaded, forKey: key as NSString, cost: cost)
        }
        return loaded
    }

    /// Small, strongly blurred cover used as the Apple Music-style player
    /// backdrop. Blurring happens once on a tiny bitmap in the background and
    /// is cached, so the full-screen layer has no live Gaussian blur cost.
    func blurredBackdrop(for url: URL, pixel: Int = 128) async -> UIImage? {
        let key = Self.key(url, pixel) + "#blur"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard let base = await image(for: url, pixel: pixel) else { return nil }
        let rendered = await Task.detached(priority: .utility) { Self.makeBlurredBackdrop(base) }.value
        if let rendered {
            let cost = Int(rendered.size.width * rendered.scale * rendered.size.height * rendered.scale * 4)
            cache.setObject(rendered, forKey: key as NSString, cost: cost)
        }
        return rendered
    }

    private nonisolated static func makeBlurredBackdrop(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return image }
        let input = CIImage(cgImage: cg)
        guard let blur = CIFilter(name: "CIGaussianBlur") else { return image }
        blur.setValue(input, forKey: kCIInputImageKey)
        blur.setValue(Float(max(10, input.extent.width * 0.11)), forKey: kCIInputRadiusKey)
        guard let blurred = blur.outputImage?.cropped(to: input.extent) else { return image }
        var output = blurred
        if let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(blurred, forKey: kCIInputImageKey)
            controls.setValue(2.0, forKey: kCIInputSaturationKey)
            controls.setValue(1.03, forKey: kCIInputContrastKey)
            if let adjusted = controls.outputImage { output = adjusted }
        }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        if let average = CIFilter(name: "CIAreaAverage") {
            average.setValue(output, forKey: kCIInputImageKey)
            average.setValue(CIVector(cgRect: input.extent), forKey: kCIInputExtentKey)
            if let averageImage = average.outputImage {
                var pixel = [UInt8](repeating: 0, count: 4)
                context.render(
                    averageImage,
                    toBitmap: &pixel,
                    rowBytes: 4,
                    bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                    format: .RGBA8,
                    colorSpace: CGColorSpaceCreateDeviceRGB()
                )
                let luminance = (
                    0.2126 * Double(pixel[0]) +
                    0.7152 * Double(pixel[1]) +
                    0.0722 * Double(pixel[2])
                ) / 255
                // Bright covers need more exposure compensation so white
                // lyrics remain readable; dark covers keep their full colour.
                let brightnessFactor = max(0, min(1, (luminance - 0.18) / 0.52))
                let exposureValue = Float(-0.10 - brightnessFactor * 0.72)
                if let exposure = CIFilter(name: "CIExposureAdjust") {
                    exposure.setValue(output, forKey: kCIInputImageKey)
                    exposure.setValue(exposureValue, forKey: kCIInputEVKey)
                    if let exposed = exposure.outputImage { output = exposed }
                }
            }
        }
        guard let outCG = context.createCGImage(output, from: input.extent) else { return image }
        return UIImage(cgImage: outCG)
    }

    /// Decodes directly to display size with ImageIO instead of keeping a
    /// full-resolution bitmap per cover in memory.
    private nonisolated static func downsample(data: Data, maxPixel: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return UIImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }
}

struct CoverImage: View {
    let urlString: String?
    let initial: String
    var width: Int = 320
    var cornerRadius: CGFloat = 14

    @State private var loaded: UIImage?
    @State private var isLoading = false

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let pixel = max(width, Int(side * 2))
            let url = coverURL(urlString, width: pixel)
            ZStack {
                if let loaded {
                    Image(uiImage: loaded)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholder(side: side)
                    if isLoading {
                        ProgressView().tint(.white.opacity(0.8))
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: url?.absoluteString) {
                guard let url else {
                    loaded = nil
                    isLoading = false
                    return
                }
                if let hit = CoverImageCache.shared.cached(url, pixel: pixel) {
                    loaded = hit
                    isLoading = false
                    return
                }
                loaded = nil
                isLoading = true
                let image = await CoverImageCache.shared.image(for: url, pixel: pixel)
                guard !Task.isCancelled else { return }
                loaded = image
                isLoading = false
            }
        }
    }

    private func placeholder(side: CGFloat) -> some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: "#a99fd1"), .wpPurple, Color(hex: "#372c60")],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            Text(initial.isEmpty ? "播" : String(initial.prefix(1)))
                .font(.system(size: max(14, side * 0.36), weight: .heavy, design: .rounded))
                .foregroundStyle(.white.opacity(0.94))
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxRowWidth = max(maxRowWidth, x - spacing)
        }
        return CGSize(width: min(maxWidth, maxRowWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct TagChip: View {
    let text: String
    var tint: Color = .wpPurple
    var background: Color = .wpPurpleLight
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(background, in: Capsule())
    }
}

struct SectionHeading: View {
    let title: String
    var subtitle: String? = nil
    var trailing: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
                if let subtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(Color.wpMuted).lineSpacing(2)
                }
            }
            Spacer(minLength: 8)
            if let trailing {
                Button(action: { action?() }) {
                    Text(trailing)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.wpPurple)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct PillButtonStyle: ButtonStyle {
    var filled: Bool = true
    var tint: Color = .wpPurple
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.bold))
            .foregroundStyle(filled ? .white : tint)
            .padding(.horizontal, 16)
            .frame(minHeight: 42)
            .background(filled ? tint : Color.wpCard, in: Capsule())
            .overlay(Capsule().strokeBorder(filled ? Color.clear : tint.opacity(0.25), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

extension View {
    /// Wraps a URL with the in-app browser if it is a wav.pub link.
    func inAppBrowser() -> some View { self }
}
