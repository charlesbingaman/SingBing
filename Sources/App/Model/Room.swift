import SwiftUI

/// How the window is shared out while the customization menu stands beside the page.
extension AppModel {
    private static var wideMenu: Double { PanelSize.appearance }
    private static var narrowMenu: Double { PanelSize.appearanceNarrow }
    private static var narrowestMenu: Double { PanelSize.appearanceNarrowest }
    /// The menu is narrower beside a page that has less than this, or the songs in the queue would lose their names.
    private static var ample: Double { 1100 }
    /// A page narrower than this gives up its queue while the menu is open. Below it the songs' names would be cut to a few letters.
    private static var enough: Double { 1048 }

    /// What the page and the menu have together.
    private var shared: Double {
        let gap = settings.choices.gapWidth
        return windowSize.width - (isFullScreen ? 2 * gap : 0) - (edge.isUpright ? stripReach(edge) + gap : 0)
    }
    private func page(beside menu: Double) -> Double { shared - menu - settings.choices.gapWidth }

    /// The strip is a whole piece: in a window, too, there is room on its three outer sides. In full screen the frame gives it.
    /// The window's three buttons stand above it and not in it.
    func stripRoom(_ edge: Edge) -> EdgeInsets {
        guard !isFullScreen else { return EdgeInsets() }
        let gap = max(DS.Size.stripRoom, settings.choices.gapWidth)
        return EdgeInsets(top: edge == .bottom ? 0 : edge == .right ? gap : DS.Size.titleBar, leading: edge == .right ? 0 : gap, bottom: edge == .top ? 0 : gap, trailing: edge == .left ? 0 : gap)
    }
    /// How far it reaches into the window, with that room.
    func stripReach(_ edge: Edge) -> Double {
        let room = stripRoom(edge)
        return edge.isUpright ? DS.Size.stripUpright + room.leading + room.trailing : DS.Size.strip + room.top + room.bottom
    }

    var menuIsOpen: Bool { panel == .appearance }
    var menuWidth: Double { page(beside: Self.wideMenu) >= Self.ample ? Self.wideMenu : page(beside: Self.narrowMenu) >= 560 ? Self.narrowMenu : Self.narrowestMenu }
    /// Between its tiles. In the narrowest menu the space gives way before the tiles do.
    var menuGap: Double { menuWidth < Self.narrowMenu ? 6 : 10 }
    /// The page's own width.
    var pageWidth: Double { menuIsOpen ? page(beside: menuWidth) : shared }
    /// The strip and the menu are never side by side.
    var menuEdge: Edge { edge == .right ? .left : .right }
    /// The width of the window as the page would know it if the menu weren't there.
    var roomWidth: Double { menuIsOpen ? windowSize.width - menuWidth - settings.choices.gapWidth : windowSize.width }
    /// Between the sections and the queue a page has no more than some 440 points.
    var isNarrow: Bool { roomWidth < 1180 }
    var queueIsFolded: Bool { menuIsOpen && windowSize.width > 0 && page(beside: menuWidth) < Self.enough }
    /// Karaoke and Inside the Song share the queue of Now Playing: open there, open here.
    var queuePage: Page { stageIsOpen ? .nowPlaying : page }
    var queueIsShown: Bool { !queueIsFolded && (settings.choices.queueShown[queuePage] ?? true) }
    /// As wide beside the library as beside a song view.
    static func queueWidth(in width: Double) -> Double { width < 1000 ? 280 : min(DS.Size.queue, max(320, width * 0.27)) }
}
