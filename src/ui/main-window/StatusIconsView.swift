import Cocoa

class StatusIconsView: FlippedView {
    struct Icon {
        var image: NSImage?
        var tooltip: String?
        var visible = false
    }

    static let spaceIdx = 0
    static let hiddenIdx = 1
    static let fullscreenIdx = 2
    static let minimizedIdx = 3

    private static let defaultSymbols: [(String, String?)] = [
        (Symbols.circledNumber(0), nil),
        (Symbols.circledSlashSign.rawValue, NSLocalizedString("App is hidden", comment: "")),
        (Symbols.circledPlusSign.rawValue, NSLocalizedString("Window is fullscreen", comment: "")),
        (Symbols.circledMinusSign.rawValue, NSLocalizedString("Window is minimized", comment: "")),
    ]

    var icons: [Icon]
    private let size = Appearance.fontHeight
    private let color = Appearance.fontColor
    private var visibleCount = 0
    private var tooltipsDirty = true
    private var tooltipStrings: [NSView.ToolTipTag: String] = [:]
    /// Single-character cell size, cached at init for the layout cache
    let iconCellSize: NSSize

    convenience init() {
        self.init(frame: .zero)
    }

    override init(frame: NSRect) {
        icons = Self.defaultSymbols.map { Icon(image: SymbolImages.image($0.0, Appearance.fontHeight, Appearance.fontColor), tooltip: $0.1) }
        iconCellSize = SymbolImages.cellSize(Appearance.fontHeight)
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    var totalWidth: CGFloat { CGFloat(visibleCount) * TilesView.layoutCache.iconWidth }

    func update(isHidden: Bool, isFullscreen: Bool, isMinimized: Bool, showSpace: Bool) {
        icons[Self.hiddenIdx].visible = isHidden
        icons[Self.fullscreenIdx].visible = isFullscreen
        icons[Self.minimizedIdx].visible = isMinimized
        icons[Self.spaceIdx].visible = showSpace
        visibleCount = icons.count(where: { $0.visible })
    }

    func setSpaceStar() {
        icons[Self.spaceIdx].image = SymbolImages.image(Symbols.circledStar.rawValue, size, color)
        icons[Self.spaceIdx].tooltip = NSLocalizedString("Window is on every Space", comment: "")
    }

    func setSpaceNumber(_ number: Int) {
        icons[Self.spaceIdx].image = SymbolImages.image(Symbols.circledNumber(number), size, color)
        icons[Self.spaceIdx].tooltip = String(format: NSLocalizedString("Window is on Space %d", comment: ""), number)
    }

    var spaceVisible: Bool { icons[Self.spaceIdx].visible }

    func layoutIcons(hWidth: CGFloat, hHeight: CGFloat, edgeInsets: CGFloat) {
        let indicatorSpace = totalWidth
        assignIfDifferent(&frame.size.width, indicatorSpace)
        assignIfDifferent(&frame.size.height, hHeight)
        let isLTR = App.shared.userInterfaceLayoutDirection == .leftToRight
        assignIfDifferent(&frame.origin.x, isLTR ? edgeInsets + hWidth - indicatorSpace : edgeInsets)
        assignIfDifferent(&frame.origin.y, edgeInsets)
        tooltipsDirty = true
        needsDisplay = true
    }

    func ensureTooltipsInstalled() {
        guard tooltipsDirty else { return }
        tooltipsDirty = false
        removeAllToolTips()
        tooltipStrings.removeAll()
        let iconWidth = TilesView.layoutCache.iconWidth
        let iconHeight = TilesView.layoutCache.iconHeight
        let isLTR = App.shared.userInterfaceLayoutDirection == .leftToRight
        let yOffset = ((frame.height - iconHeight) / 2).rounded()
        var offset = CGFloat(0)
        for icon in icons {
            guard icon.visible else { continue }
            offset += iconWidth
            let x = isLTR ? frame.width - offset : offset - iconWidth
            if let tooltip = icon.tooltip {
                let tag = addToolTip(NSRect(x: x, y: yOffset, width: iconWidth, height: iconHeight), owner: self, userData: nil)
                tooltipStrings[tag] = tooltip
            }
        }
    }

    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        return tooltipStrings[tag] ?? ""
    }

    override func draw(_ dirtyRect: NSRect) {
        guard visibleCount > 0 else { return }
        let iconWidth = TilesView.layoutCache.iconWidth
        let iconHeight = TilesView.layoutCache.iconHeight
        let isLTR = App.shared.userInterfaceLayoutDirection == .leftToRight
        let yOffset = ((frame.height - iconHeight) / 2).rounded()
        var offset = CGFloat(0)
        for icon in icons {
            guard icon.visible else { continue }
            offset += iconWidth
            let x = isLTR ? frame.width - offset : offset - iconWidth
            if let image = icon.image {
                SymbolImages.draw(image, centeredIn: NSRect(x: x, y: yOffset, width: iconWidth, height: iconHeight))
            }
        }
    }
}
