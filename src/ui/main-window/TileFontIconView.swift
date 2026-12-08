import Cocoa

/// SF Symbols names. AltTab drew these as glyphs from a bundled copy of Apple's SF Pro font, which may not be
/// redistributed; we draw the same symbols from the system instead
enum Symbols: String {
    case circledPlusSign = "plus.circle"
    case circledMinusSign = "minus.circle"
    case circledSlashSign = "slash.circle"
    case circledStar = "asterisk.circle"
    case filledCircledStar = "asterisk.circle.fill"
    case circledInfo = "info.circle"

    /// SF Symbols has circled numbers from 0 to 50
    static func circledNumber(_ number: Int) -> String {
        (0...50).contains(number) ? "\(number).circle" : "circle"
    }
}

/// tinted SF Symbols images, sized like the font glyphs they replace
enum SymbolImages {
    private struct CacheKey: Hashable {
        var name: String
        var size: CGFloat
        var colorKey: String
    }

    private static var cache = [CacheKey: NSImage]()

    static func pointSize(_ size: CGFloat) -> CGFloat {
        (size * 0.85).rounded()
    }

    /// same cell as a glyph line of the font AltTab used, so layouts are unchanged
    static func cellSize(_ size: CGFloat) -> NSSize {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: pointSize(size)), .paragraphStyle: TileFontIconView.paragraphStyle]
        let height = NSAttributedString(string: "0", attributes: attributes).size().height
        return NSSize(width: image(Symbols.circledNumber(0), size, .black)?.size.width ?? height, height: height)
    }

    static func image(_ name: String, _ size: CGFloat, _ color: NSColor) -> NSImage? {
        let key = CacheKey(name: name, size: size, colorKey: colorKey(color))
        if let cached = cache[key] { return cached }
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: pointSize(size), weight: .regular))?.tinted(color) else { return nil }
        cache[key] = image
        return image
    }

    static func warm(_ names: [String], _ size: CGFloat, _ color: NSColor) {
        names.forEach { _ = image($0, size, color) }
    }

    static func draw(_ image: NSImage, centeredIn cell: NSRect) {
        let origin = NSPoint(x: (cell.midX - image.size.width / 2).rounded(), y: (cell.midY - image.size.height / 2).rounded())
        image.draw(in: NSRect(origin: origin, size: image.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private static func colorKey(_ color: NSColor) -> String {
        (color.usingColorSpace(.deviceRGB) ?? color).description
    }
}

class TileFontIconView: NSView {
    enum Rendering {
        case symbol
        case badge
    }

    static let paragraphStyle = {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 0.85
        return paragraphStyle
    }()

    private struct BadgeSizing {
        static let containerFromIconRatio = CGFloat(0.43)
        static let textFromContainerRatio = CGFloat(0.57)
        static let minContainerHeight = CGFloat(11)
        static let minTextHeight = CGFloat(8)
        static let maxTextHeight = CGFloat(18)
        static let horizontalPaddingRatio = CGFloat(0.10)
        static let minHorizontalPadding = CGFloat(2)
        static let appIconsMinRectWidthRatio = CGFloat(1.35)
        static let maxDigits = 4
    }

    private struct BadgeMetrics {
        let containerHeight: CGFloat
        let textHeight: CGFloat
    }

    static func badgeBaseSize(forIconSize iconSize: CGFloat) -> CGFloat {
        max((iconSize * BadgeSizing.containerFromIconRatio).rounded(), BadgeSizing.minContainerHeight)
    }

    private let rendering: Rendering
    private let symbolSize: CGFloat
    private let symbolColor: NSColor
    private let badgeFillColor: NSColor
    private let badgeTextColor: NSColor
    private let badgeFont: NSFont
    private let badgeContainerHeight: CGFloat
    private let badgeHorizontalPadding: CGFloat
    private var text = ""
    private var symbolImage: NSImage?
    private var cachedBadgeAttributedString: NSAttributedString?
    private var cachedBadgeTextSize = NSSize.zero

    convenience init(symbol: Symbols, tooltip: String? = nil, size: CGFloat = Appearance.fontHeight, color: NSColor = Appearance.fontColor) {
        self.init(rendering: .symbol, initialText: symbol.rawValue, size: size, symbolColor: color, badgeFillColor: .clear, badgeTextColor: .clear)
        toolTip = tooltip
        frame.size = symbolSizeForCurrentText()
    }

    convenience init(badgeSize: CGFloat,
                     fillColor: NSColor = NSColor(srgbRed: 1, green: 0.25, blue: 0.2, alpha: 0.9),
                     textColor: NSColor = .white) {
        self.init(rendering: .badge, initialText: "0", size: badgeSize, symbolColor: .clear, badgeFillColor: fillColor, badgeTextColor: textColor)
        frame.size = badgeFrameSize(textWidth: maxBadgeTextWidth(), text: String(repeating: "8", count: BadgeSizing.maxDigits))
    }

    init(rendering: Rendering,
         initialText: String,
         size: CGFloat,
         symbolColor: NSColor,
         badgeFillColor: NSColor,
         badgeTextColor: NSColor) {
        self.rendering = rendering
        self.symbolSize = size
        self.symbolColor = symbolColor
        self.badgeFillColor = badgeFillColor
        self.badgeTextColor = badgeTextColor
        let badgeMetrics = Self.badgeMetrics(size)
        badgeContainerHeight = badgeMetrics.containerHeight
        badgeHorizontalPadding = Self.badgeHorizontalPadding(badgeMetrics.containerHeight)
        badgeFont = NSFont.systemFont(ofSize: badgeMetrics.textHeight)
        text = initialText
        super.init(frame: .zero)
        symbolImage = rendering == .symbol ? SymbolImages.image(initialText, size, symbolColor) : nil
        if rendering == .badge {
            cachedBadgeAttributedString = badgeAttributedText(initialText)
            cachedBadgeTextSize = cachedBadgeAttributedString!.size()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    override var isOpaque: Bool { false }
    override var intrinsicContentSize: NSSize { frame.size }

    func setText(_ text: String) {
        guard text.count <= 4 && rendering == .badge else { setFilledStar(); return }
        replaceTextIfNeeded(text)
    }

    func setStar() {
        setStarLike(false)
    }

    func setFilledStar() {
        setStarLike(true)
    }

    override func draw(_ dirtyRect: NSRect) {
        if rendering == .badge {
            drawBadge()
        } else {
            drawSymbol()
        }
    }

    private func setStarLike(_ filled: Bool) {
        let star = rendering == .badge ? "" : (filled ? Symbols.filledCircledStar.rawValue : Symbols.circledStar.rawValue)
        replaceTextIfNeeded(star)
    }

    private func replaceTextIfNeeded(_ newText: String) {
        guard newText != text else { return }
        text = newText
        if rendering == .symbol {
            symbolImage = SymbolImages.image(newText, symbolSize, symbolColor)
            frame.size = symbolSizeForCurrentText()
            invalidateIntrinsicContentSize()
        } else {
            cachedBadgeAttributedString = badgeAttributedText(newText)
            cachedBadgeTextSize = cachedBadgeAttributedString!.size()
        }
        needsDisplay = true
    }

    private func drawSymbol() {
        guard let symbolImage else { return }
        SymbolImages.draw(symbolImage, centeredIn: bounds)
    }

    private func drawBadge() {
        let badgeRect = anchoredBadgeRect()
        let innerRect = badgeRect
        let innerPath = NSBezierPath(roundedRect: innerRect, xRadius: innerRect.height / 2, yRadius: innerRect.height / 2)
        badgeFillColor.setFill()
        innerPath.fill()
        guard let cachedBadgeAttributedString else { return }
        let textSize = cachedBadgeTextSize
        let textPoint = NSPoint(x: innerRect.midX - textSize.width / 2, y: innerRect.midY - textSize.height / 2)
        cachedBadgeAttributedString.draw(at: textPoint)
    }

    private func anchoredBadgeRect() -> NSRect {
        let size = badgeFrameSize(textWidth: cachedBadgeTextSize.width, text: text)
        return NSRect(x: (frame.width - size.width).rounded(), y: 0, width: size.width, height: size.height)
    }

    private func symbolSizeForCurrentText() -> NSSize {
        symbolImage == nil ? .zero : SymbolImages.cellSize(symbolSize)
    }

    private func badgeFrameSize(textWidth: CGFloat, text: String) -> NSSize {
        let height = badgeContainerHeight
        var width = max(height, textWidth + badgeHorizontalPadding * 2)
        if Preferences.appearanceStyle == .appIcons, text.count > 1 {
            let minRectWidth = (height * BadgeSizing.appIconsMinRectWidthRatio).rounded(.up)
            width = max(width, minRectWidth)
        }
        return NSSize(width: ceil(width), height: ceil(height))
    }

    private func badgeAttributedText(_ value: String) -> NSAttributedString {
        NSAttributedString(string: value, attributes: [.font: badgeFont, .foregroundColor: badgeTextColor])
    }

    private func badgeTextWidth(_ value: String) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: badgeFont]
        return NSAttributedString(string: value, attributes: attrs).size().width
    }

    private static func badgeHorizontalPadding(_ height: CGFloat) -> CGFloat {
        max(BadgeSizing.minHorizontalPadding, (height * BadgeSizing.horizontalPaddingRatio).rounded())
    }

    private func maxBadgeTextWidth() -> CGFloat {
        badgeTextWidth(String(repeating: "8", count: BadgeSizing.maxDigits))
    }

    private static func badgeMetrics(_ size: CGFloat) -> BadgeMetrics {
        let rawContainerHeight = max(BadgeSizing.minContainerHeight, size.rounded())
        let textHeight = badgeTextHeight(fromRawContainerHeight: rawContainerHeight)
        let compactContainerHeight = (textHeight / BadgeSizing.textFromContainerRatio).rounded(.up)
        let containerHeight = max(BadgeSizing.minContainerHeight, min(rawContainerHeight, compactContainerHeight))
        return BadgeMetrics(containerHeight: containerHeight, textHeight: textHeight)
    }

    private static func badgeTextHeight(fromRawContainerHeight rawContainerHeight: CGFloat) -> CGFloat {
        min(max((rawContainerHeight * BadgeSizing.textFromContainerRatio).rounded(), BadgeSizing.minTextHeight), BadgeSizing.maxTextHeight)
    }

}
