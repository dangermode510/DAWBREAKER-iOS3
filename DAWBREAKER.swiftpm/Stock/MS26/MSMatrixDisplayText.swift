// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI

/// Tiny original 5×7 dot-matrix display renderer. It uses one Canvas and no timer,
/// so it stays essentially idle until the displayed string changes.
struct MatrixDisplayText: View {
    let text: String
    var pixelSize: CGFloat = 3
    var spacing: CGFloat = 1.2
    var color: Color = MS26Palette.memoryRed

    private var normalized: String {
        String(text.uppercased().prefix(24))
    }

    var body: some View {
        Canvas { context, size in
            let glyphWidth = pixelSize * 5 + spacing * 4
            let advance = glyphWidth + pixelSize * 1.8
            var x: CGFloat = 0

            // All lit dots go into one path and are filled once (one draw call, not hundreds).
            var dots = Path()
            for character in normalized {
                let rows = MatrixGlyphs.bits(for: character)
                for rowIndex in 0..<rows.count {
                    let row = rows[rowIndex]
                    for columnIndex in 0..<5 where row & (UInt8(16) >> UInt8(columnIndex)) != 0 {
                        let rect = CGRect(
                            x: x + CGFloat(columnIndex) * (pixelSize + spacing),
                            y: CGFloat(rowIndex) * (pixelSize + spacing),
                            width: pixelSize,
                            height: pixelSize
                        )
                        dots.addRoundedRect(in: rect, cornerSize: CGSize(width: pixelSize * 0.18, height: pixelSize * 0.18))
                    }
                }
                x += advance
                if x > size.width { break }
            }
            context.fill(dots, with: .color(color))
        }
        .frame(height: pixelSize * 7 + spacing * 6)
        .accessibilityLabel(text)
    }
}

private enum MatrixGlyphs {
    private static let blank = ["00000","00000","00000","00000","00000","00000","00000"]
    private static let unknown = ["11111","00001","00010","00100","00100","00000","00100"]

    /// Each glyph as 7 rows of 5 bits (leftmost dot = 16). Built once, then just looked up.
    static func bits(for character: Character) -> [UInt8] {
        compiled[character] ?? compiledUnknown
    }

    private static let compiled: [Character: [UInt8]] = {
        var result: [Character: [UInt8]] = [:]
        for (key, rows) in table {
            guard let character = key.first else { continue }
            result[character] = rows.map { UInt8($0, radix: 2) ?? 0 }
        }
        return result
    }()

    private static let compiledUnknown: [UInt8] = unknown.map { UInt8($0, radix: 2) ?? 0 }

    private static let table: [String: [String]] = [
        " ": blank,
        "A": ["01110","10001","10001","11111","10001","10001","10001"],
        "B": ["11110","10001","10001","11110","10001","10001","11110"],
        "C": ["01111","10000","10000","10000","10000","10000","01111"],
        "D": ["11110","10001","10001","10001","10001","10001","11110"],
        "E": ["11111","10000","10000","11110","10000","10000","11111"],
        "F": ["11111","10000","10000","11110","10000","10000","10000"],
        "G": ["01111","10000","10000","10111","10001","10001","01111"],
        "H": ["10001","10001","10001","11111","10001","10001","10001"],
        "I": ["11111","00100","00100","00100","00100","00100","11111"],
        "J": ["00111","00010","00010","00010","10010","10010","01100"],
        "K": ["10001","10010","10100","11000","10100","10010","10001"],
        "L": ["10000","10000","10000","10000","10000","10000","11111"],
        "M": ["10001","11011","10101","10101","10001","10001","10001"],
        "N": ["10001","11001","10101","10011","10001","10001","10001"],
        "O": ["01110","10001","10001","10001","10001","10001","01110"],
        "P": ["11110","10001","10001","11110","10000","10000","10000"],
        "Q": ["01110","10001","10001","10001","10101","10010","01101"],
        "R": ["11110","10001","10001","11110","10100","10010","10001"],
        "S": ["01111","10000","10000","01110","00001","00001","11110"],
        "T": ["11111","00100","00100","00100","00100","00100","00100"],
        "U": ["10001","10001","10001","10001","10001","10001","01110"],
        "V": ["10001","10001","10001","10001","10001","01010","00100"],
        "W": ["10001","10001","10001","10101","10101","11011","10001"],
        "X": ["10001","10001","01010","00100","01010","10001","10001"],
        "Y": ["10001","10001","01010","00100","00100","00100","00100"],
        "Z": ["11111","00001","00010","00100","01000","10000","11111"],
        "0": ["01110","10001","10011","10101","11001","10001","01110"],
        "1": ["00100","01100","00100","00100","00100","00100","01110"],
        "2": ["01110","10001","00001","00010","00100","01000","11111"],
        "3": ["11110","00001","00001","01110","00001","00001","11110"],
        "4": ["00010","00110","01010","10010","11111","00010","00010"],
        "5": ["11111","10000","10000","11110","00001","00001","11110"],
        "6": ["01110","10000","10000","11110","10001","10001","01110"],
        "7": ["11111","00001","00010","00100","01000","01000","01000"],
        "8": ["01110","10001","10001","01110","10001","10001","01110"],
        "9": ["01110","10001","10001","01111","00001","00001","01110"],
        "-": ["00000","00000","00000","11111","00000","00000","00000"],
        "/": ["00001","00010","00010","00100","01000","01000","10000"],
        ":": ["00000","00100","00100","00000","00100","00100","00000"],
        ".": ["00000","00000","00000","00000","00000","00110","00110"],
        "+": ["00000","00100","00100","11111","00100","00100","00000"],
        "%": ["11001","11010","00010","00100","01000","01011","10011"],
        "#": ["01010","01010","11111","01010","11111","01010","01010"],
        "♯": ["01010","01010","11111","01010","11111","01010","01010"],
        "×": ["00000","10001","01010","00100","01010","10001","00000"],
        ">": ["01000","00100","00010","00001","00010","00100","01000"],
        "<": ["00010","00100","01000","10000","01000","00100","00010"],
        "·": ["00000","00000","00000","00100","00000","00000","00000"],
        "*": ["00000","10101","01110","11111","01110","10101","00000"]
    ]
}

enum MS26Palette {
    // 0.5.6 approved ANALOG skin. All effects are static; no timers or animated
    // textures are used, keeping UI work away from the realtime audio thread.
    static let background = Color(red: 0.018, green: 0.018, blue: 0.017)
    static let panel = Color(red: 0.070, green: 0.069, blue: 0.064)
    static let panelRaised = Color(red: 0.102, green: 0.098, blue: 0.088)
    static let panelHighlight = Color(red: 0.128, green: 0.119, blue: 0.101)
    static let panelShadow = Color(red: 0.012, green: 0.012, blue: 0.011)
    static let text = Color(red: 0.94, green: 0.90, blue: 0.80)
    static let dim = Color(red: 0.69, green: 0.65, blue: 0.56)
    static let amber = Color(red: 0.93, green: 0.63, blue: 0.25)
    static let teal = Color(red: 0.38, green: 0.68, blue: 0.60)
    static let cream = Color(red: 0.96, green: 0.91, blue: 0.80)
    static let brass = Color(red: 0.62, green: 0.47, blue: 0.28)
    static let panelEdge = Color(red: 0.35, green: 0.30, blue: 0.23)
    static let memoryRed = Color(red: 1.0, green: 0.13, blue: 0.15)
    static let line = Color(red: 0.94, green: 0.88, blue: 0.74).opacity(0.18)
}
