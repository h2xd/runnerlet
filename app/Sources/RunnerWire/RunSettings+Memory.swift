extension RunSettings {
    /// More digits than this are no amount of RAM, and could overflow.
    public static let memoryDigits = 15

    /// `memory` as a number, 0 when it is none. The engine writes it like "3g"
    /// or "3584m".
    public var memoryMB: Int {
        get {
            let digits = memory.prefix { $0.isNumber }
            let number = digits.count > Self.memoryDigits ? 0 : Int(digits) ?? 0
            return switch memory.lowercased().drop(while: \.isNumber).first {
            case "g": number * 1024
            case "k": number / 1024
            case nil: number / 1_048_576
            default: number
            }
        }
        set { memory = newValue % 1024 == 0 ? "\(newValue / 1024)g" : "\(newValue)m" }
    }
}
