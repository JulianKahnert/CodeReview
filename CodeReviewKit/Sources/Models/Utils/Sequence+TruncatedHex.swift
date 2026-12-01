extension Sequence<UInt8> {
    /// The leading `bytes` of a digest as lowercase hex — short enough to read and to use as a
    /// file name, long enough that a collision is not a real risk at this scale.
    func truncatedHex(bytes: Int) -> String {
        let digits = Array("0123456789abcdef")
        var hex = ""
        hex.reserveCapacity(2 * bytes)
        for byte in prefix(bytes) {
            hex.append(digits[Int(byte >> 4)])
            hex.append(digits[Int(byte & 0x0F)])
        }
        return hex
    }
}
