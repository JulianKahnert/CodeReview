/// A colour the host named in six hex digits, and the one adjustment this app makes to it: a
/// label picked for github.com is not automatically legible on this card's material.
struct HexColor: Equatable {
    let red: Double
    let green: Double
    let blue: Double

    /// `nil` for anything that is not exactly six hex digits — including a leading `#`.
    init?(_ digits: String) {
        // `UInt32(_:radix:)` alone would also accept a leading `+` or `-`.
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit),
              let value = UInt32(digits, radix: 16)
        else { return nil }
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    private init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// The same hue and saturation, with brightness pulled into `band`.
    func clampingBrightness(into band: ClosedRange<Double>) -> HexColor {
        let (hue, saturation, brightness) = Self.hsb(red: red, green: green, blue: blue)
        let clamped = brightness.clamped(to: band)
        let (newRed, newGreen, newBlue) = Self.rgb(hue: hue, saturation: saturation, brightness: clamped)
        return HexColor(red: newRed, green: newGreen, blue: newBlue)
    }

    private static func hsb(red: Double, green: Double, blue: Double) -> (hue: Double, saturation: Double, brightness: Double) {
        let maxChannel = max(red, green, blue)
        let minChannel = min(red, green, blue)
        let delta = maxChannel - minChannel
        let brightness = maxChannel
        let saturation = maxChannel == 0 ? 0 : delta / maxChannel
        guard delta != 0 else { return (0, saturation, brightness) }

        var hue: Double
        if maxChannel == red {
            hue = (green - blue) / delta
        } else if maxChannel == green {
            hue = 2 + (blue - red) / delta
        } else {
            hue = 4 + (red - green) / delta
        }
        hue *= 60
        if hue < 0 { hue += 360 }
        return (hue, saturation, brightness)
    }

    private static func rgb(hue: Double, saturation: Double, brightness: Double) -> (red: Double, green: Double, blue: Double) {
        guard saturation != 0 else { return (brightness, brightness, brightness) }

        let sector = hue / 60
        let sectorIndex = Int(sector) % 6
        let fraction = sector - sector.rounded(.down)
        let minComponent = brightness * (1 - saturation)
        let fallingComponent = brightness * (1 - saturation * fraction)
        let t = brightness * (1 - saturation * (1 - fraction))

        switch sectorIndex {
        case 0: return (brightness, t, minComponent)
        case 1: return (fallingComponent, brightness, minComponent)
        case 2: return (minComponent, brightness, t)
        case 3: return (minComponent, fallingComponent, brightness)
        case 4: return (t, minComponent, brightness)
        default: return (brightness, minComponent, fallingComponent)
        }
    }
}
