import CoreGraphics
import Foundation
import PlayerDomain
import Testing

@Test func dockingSnapsOnlyAdjacentEdgesWithinEightPoints() {
    let docking = WindowDocking()
    let player = CGRect(x: 100, y: 400, width: 600, height: 220)
    let equalizer = CGRect(x: 140, y: 152, width: 550, height: 240)
    let visible: [WindowDocking.Panel: CGRect] = [.player: player]
    let snap = docking.closestSnap(for: .equalizer, frame: equalizer, visible: visible)
    #expect(snap?.target == .player)
    #expect(snap?.frame.maxY == player.minY - WindowDocking.gap)
    #expect(docking.closestSnap(for: .equalizer, frame: equalizer.offsetBy(dx: 0, dy: -5), visible: visible) == nil)
    #expect(docking.closestSnap(for: .equalizer, frame: equalizer.offsetBy(dx: 700, dy: 0), visible: visible) == nil)
}

@Test func dockingRejectsCyclesAndPreservesBranchAfterDetach() {
    var docking = WindowDocking()
    docking.attach(.playlist, to: .player)
    docking.attach(.equalizer, to: .playlist)
    docking.attach(.playlist, to: .equalizer)
    #expect(docking.parent(of: .playlist) == .player)
    #expect(docking.branch(from: .player) == Set(WindowDocking.Panel.allCases))
    docking.detach(.playlist)
    #expect(docking.branch(from: .player) == [.player])
    #expect(docking.branch(from: .playlist) == [.playlist, .equalizer])
}

@Test func monitorRecoveryFitsWindowAndKeepsOversizedTitleBarVisible() {
    let screen = CGRect(x: -700, y: 25, width: 700, height: 900)
    let offscreen = CGRect(x: 4000, y: -4000, width: 610, height: 290)
    #expect(screen.contains(WindowDocking.fit(offscreen, within: screen)))
    let oversized = CGRect(x: 800, y: -40, width: 900, height: 1100)
    let fit = WindowDocking.fit(oversized, within: screen)
    #expect(fit.maxY == screen.maxY)
    #expect(fit.minX == screen.minX)
}

@Test func verticalStackKeepsLeftEdgesAndMovesTheGroupIntoView() throws {
    let screen = CGRect(x: -1400, y: 24, width: 1400, height: 850)
    let player = CGRect(x: -281, y: 200, width: 275, height: 146)
    let sizes = [CGSize(width: 275, height: 116), CGSize(width: 400, height: 310)]
    let frames = try #require(WindowDocking.verticalStack(below: player, sizes: sizes, within: screen))

    #expect(frames.map(\.minX) == [-400, -400, -400])
    #expect(frames.map(\.size) == [player.size] + sizes)
    #expect(frames[0].minY - frames[1].maxY == WindowDocking.gap)
    #expect(frames[1].minY - frames[2].maxY == WindowDocking.gap)
    #expect(frames[2].minY == screen.minY)
    #expect(frames.allSatisfy { screen.contains($0) })
    #expect(WindowDocking.verticalStack(below: player, sizes: sizes, within: .init(x: 0, y: 0, width: 900, height: 500)) == nil)
    #expect(WindowDocking.verticalStack(below: player, sizes: [], within: screen) == [player])
}

@Test func panelScalingUsesOneFactorAndFitsDifferentDisplays() {
    let size = CGSize(width: 320, height: 100)
    #expect(PanelScaling.dragged(from: 1, logicalSize: size, by: CGPoint(x: 160, y: -50)) == 1.5)
    #expect(PanelScaling.dragged(from: 1, logicalSize: size, by: CGPoint(x: -160, y: 50)) == 0.75)
    #expect(PanelScaling.dragged(from: PanelScaling.glassDefault, logicalSize: size, by: .zero,
                                 minimum: PanelScaling.glassMinimum) == 0.7)
    #expect(PanelScaling.dragged(from: PanelScaling.glassDefault, logicalSize: size, by: CGPoint(x: -160, y: 50),
                                 minimum: PanelScaling.glassMinimum) == PanelScaling.glassMinimum)
    #expect(PanelScaling.dragged(from: 2, logicalSize: size, by: CGPoint(x: 1600, y: -500)) == 7)
    #expect(PanelScaling.fitted(3, logicalSize: size, within: CGSize(width: 800, height: 900)) == 2.5)
    #expect(PanelScaling.fitted(3, logicalSize: size, within: CGSize(width: 1920, height: 1080)) == 3)
    #expect(PanelScaling.fitted(1, logicalSize: size, within: CGSize(width: 960, height: 75)) == 0.75)
}

@Test func panelColumnsKeepAnOversizeStackVisibleWithoutChangingWindowSizes() throws {
    let screen = CGRect(x: 0, y: 45, width: 1512, height: 897)
    let player = CGRect(x: 520, y: 480, width: 660, height: 300)
    let eq = CGSize(width: 650, height: 320)
    let playlist = CGSize(width: 620, height: 330)
    let frames = try #require(WindowDocking.columns(below: player, lower: [eq], beside: playlist, within: screen))
    #expect(frames.map(\.size) == [player.size, eq, playlist])
    #expect(frames.allSatisfy { screen.contains($0) })
    #expect(frames[0].minY - frames[1].maxY == WindowDocking.gap)
    #expect(frames[2].minX - frames[0].maxX == WindowDocking.gap)
}

@Test func alignedSnapRoundsToSharedEdgesAndSkipsOccupiedSides() throws {
    let docking = WindowDocking()
    let player = CGRect(x: 100, y: 400, width: 350, height: 150)
    let below = CGRect(x: 117, y: 247, width: 520, height: 150)
    let snap = try #require(docking.closestSnap(for: .playlist, frame: below, visible: [.player: player], alignEdges: true))
    #expect(snap.attachment == .init(target: .player, side: .below))
    #expect(snap.frame.minX == player.minX)
    #expect(player.minY - snap.frame.maxY == WindowDocking.gap)
    #expect(docking.closestSnap(for: .playlist, frame: below, visible: [.player: player], alignEdges: true) { _ in false } == nil)
    let right = CGRect(x: 453, y: 370, width: 210, height: 150)
    let lateral = try #require(docking.closestSnap(for: .equalizer, frame: right, visible: [.player: player], alignEdges: true))
    #expect(lateral.attachment == .init(target: .player, side: .right))
    #expect(lateral.frame.minX - player.maxX == WindowDocking.gap)
    #expect(lateral.frame.maxY == player.maxY)
}

@Test func exactEdgesSurviveResizingThreeDockedWindows() throws {
    var docking = WindowDocking()
    docking.attach(.equalizer, to: .player, side: .below)
    docking.attach(.playlist, to: .equalizer, side: .below)
    for scale: CGFloat in [0.6, 0.9, 1.3] {
        let sizes: [WindowDocking.Panel: CGSize] = [
            .player: CGSize(width: 660 * scale, height: 289 * scale),
            .equalizer: CGSize(width: 660 * scale, height: 289 * scale),
            .playlist: CGSize(width: 840 * scale, height: 340 * scale)
        ]
        let frames = docking.frames(from: .player, sizes: sizes, topLeft: CGPoint(x: 60, y: 760))
        let player = try #require(frames[.player])
        let equalizer = try #require(frames[.equalizer])
        let playlist = try #require(frames[.playlist])
        #expect(player.minX == equalizer.minX && equalizer.minX == playlist.minX)
        #expect(abs(player.minY - equalizer.maxY - WindowDocking.gap) < 0.0001)
        #expect(abs(equalizer.minY - playlist.maxY - WindowDocking.gap) < 0.0001)
        #expect(playlist.size == sizes[.playlist])
    }
    docking.detach(.equalizer)
    #expect(docking.branch(from: .player) == [.player])
    #expect(docking.branch(from: .equalizer) == [.equalizer, .playlist])
}

@Test func slowlyMovingBetweenOffsetDisplaysKeepsDockedSeams() throws {
    var docking = WindowDocking()
    docking.attach(.equalizer, to: .player)
    docking.attach(.playlist, to: .equalizer)
    let main = CGRect(x: -263, y: 610, width: 429, height: 187)
    // Only the root's position anchors the stack. The other origins may come from different displays.
    let originals: [WindowDocking.Panel: CGRect] = [
        .player: main,
        .equalizer: CGRect(x: -260, y: 400, width: 429, height: 187),
        .playlist: CGRect(x: -250, y: 350, width: 540, height: 231)
    ]

    for step in 0...180 {
        let offset = CGPoint(x: 2 * step, y: -step)
        let frames = docking.movedFrames(from: originals, by: offset)
        let player = try #require(frames[.player])
        let equalizer = try #require(frames[.equalizer])
        let playlist = try #require(frames[.playlist])
        #expect(player == main.offsetBy(dx: offset.x, dy: offset.y))
        #expect(player.minX == equalizer.minX && equalizer.minX == playlist.minX)
        #expect(player.minY - equalizer.maxY == WindowDocking.gap && equalizer.minY - playlist.maxY == WindowDocking.gap)
        #expect(playlist.size == originals[.playlist]?.size)
    }

    docking.detach(.playlist)
    let frames = docking.movedFrames(from: originals, by: CGPoint(x: 360, y: -180))
    #expect(frames[.playlist] == originals[.playlist]?.offsetBy(dx: 360, dy: -180))
}
