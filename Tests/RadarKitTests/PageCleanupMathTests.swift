import Foundation
import Testing

/// An RGBA8 bitmap with `count` pixels of each colour, in order.
private func bitmap(_ parts: [(count: Int, rgb: (UInt8, UInt8, UInt8))]) -> [UInt8] {
    parts.flatMap { part in (0..<part.count).flatMap { _ in [part.rgb.0, part.rgb.1, part.rgb.2, 255] } }
}

private func close(_ a: Double, _ b: Double, _ tolerance: Double = 0.01) -> Bool { abs(a - b) <= tolerance }

@Suite struct PageCleanupMathTests {
    @Test func whitePageHasWhitePaperAndNoGain() {
        let paper = PageCleanupMath.paperColor(rgba: bitmap([(900, (255, 255, 255)), (100, (20, 20, 20))]))
        #expect(close(paper.x, 1) && close(paper.y, 1) && close(paper.z, 1))
        let gains = PageCleanupMath.whiteningGains(paper: paper)
        #expect(close(gains.x, 1) && close(gains.y, 1) && close(gains.z, 1))
    }

    @Test func yellowPageGivesItsPaperColour() {
        let paper = PageCleanupMath.paperColor(rgba: bitmap([(850, (250, 235, 190)), (150, (40, 35, 30))]))
        #expect(close(paper.x, 250 / 255) && close(paper.y, 235 / 255) && close(paper.z, 190 / 255))
        let gains = PageCleanupMath.whiteningGains(paper: paper)
        #expect(close(gains.z, 255 / 190))
    }

    @Test func pictureWithWhiteMarginsStillFindsThePaper() {
        let paper = PageCleanupMath.paperColor(rgba: bitmap([(800, (60, 70, 80)), (200, (245, 240, 220))]))
        #expect(close(paper.x, 245 / 255) && close(paper.z, 220 / 255))
    }

    @Test func darkPaperGainIsCapped() {
        let gains = PageCleanupMath.whiteningGains(paper: SIMD3(0.1, 0.2, 0.9))
        #expect(close(gains.x, 1 / PageCleanupMath.darkestPaper) && close(gains.y, 1 / PageCleanupMath.darkestPaper))
        #expect(close(gains.z, 1 / 0.9))
    }

    @Test func strengthScalesTheGains() {
        let gains = SIMD3(2.0, 1.5, 1.0)
        #expect(PageCleanupMath.scaledGains(gains, strength: 0) == SIMD3(1, 1, 1))
        #expect(PageCleanupMath.scaledGains(gains, strength: 0.5) == SIMD3(1.5, 1.25, 1))
        #expect(PageCleanupMath.scaledGains(gains, strength: 1) == gains)
    }

    @Test func channelTransformMapsPaperToWhiteAndBlackPointToBlack() {
        let t = PageCleanupMath.channelTransform(gain: 1.25, blackPoint: 0.1)
        #expect(close(0.8 * t.scale + t.bias, 1))      // paper 0.8 becomes white
        #expect(close(0.08 * t.scale + t.bias, 0))     // 0.1 after the gain becomes black
        let none = PageCleanupMath.channelTransform(gain: 1, blackPoint: 0)
        #expect(none.scale == 1 && none.bias == 0)
    }

    @Test func blackPointGrowsWithStrengthAndIsZeroWhenOff() {
        #expect(PageCleanupMath.blackPoint(for: .off, strength: 1) == 0)
        #expect(PageCleanupMath.blackPoint(for: .whitenPaper, strength: 0) == 0)
        #expect(PageCleanupMath.blackPoint(for: .blackAndWhite, strength: 1) > PageCleanupMath.blackPoint(for: .whitenPaper, strength: 1))
    }

    @Test func settingsAreActiveOnlyWithAModeAndStrength() {
        #expect(!PageCleanupSettings.off.isActive)
        #expect(!PageCleanupSettings(mode: .whitenPaper, strength: 0).isActive)
        #expect(PageCleanupSettings(mode: .blackAndWhite, strength: 0.8).isActive)
        #expect(PageCleanupSettings().strength == 0.8)
    }
}
