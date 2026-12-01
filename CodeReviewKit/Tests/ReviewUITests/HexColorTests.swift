import Testing

@testable import ReviewUI

/// The arithmetic the label chip's colour is built on: parsing six hex digits, and pulling
/// brightness into a band without moving hue or saturation (issue #102).
@Suite("Hex colour")
struct HexColorTests {
    @Test("Six hex digits parse in either case, and anything else is refused")
    func parsingAcceptsOnlySixDigits() {
        #expect(HexColor("d73a4a") != nil)
        #expect(HexColor("D73A4A") != nil)
        #expect(HexColor("#d73a4a") == nil)
        #expect(HexColor("d73a4") == nil)
        #expect(HexColor("not-a-colour") == nil)
        // Six characters, so `count == 6` alone would let both through: `UInt32(_:radix:)`
        // honours a leading `+` and would otherwise parse it as `0x0d73a4`.
        #expect(HexColor("+d73a4") == nil)
        #expect(HexColor("zzzzzz") == nil)
    }

    @Test("Black is lifted into the dark band, and white is pulled into the light one")
    func clampingLiftsAndPullsTheExtremes() throws {
        let dark = 0.55...0.95
        let light = 0.20...0.62

        let black = try #require(HexColor("000000")).clampingBrightness(into: dark)
        let white = try #require(HexColor("ffffff")).clampingBrightness(into: light)

        #expect(black.red >= 0.55 && black.red <= 0.95)
        #expect(white.red >= 0.20 && white.red <= 0.62)
    }

    @Test("A colour already inside the band is left untouched")
    func aColourAlreadyInsideTheBandIsUnchanged() throws {
        // Achromatic, so the RGB→HSB→RGB round trip is exact rather than a floating-point
        // approximation: hue and saturation are both moot at zero saturation.
        let color = try #require(HexColor("606060"))
        let band = 0.20...0.62

        #expect(color.clampingBrightness(into: band) == color)
    }
}
