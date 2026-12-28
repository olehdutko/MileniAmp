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
    #expect(snap?.frame.maxY == player.minY)
    #expect(docking.closestSnap(for: .equalizer, frame: equalizer.offsetBy(dx: 0, dy: -1), visible: visible) == nil)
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
    #expect(frames[0].minY == frames[1].maxY)
    #expect(frames[1].minY == frames[2].maxY)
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
    #expect(frames[0].minY == frames[1].maxY)
    #expect(frames[0].maxX == frames[2].minX)
}
