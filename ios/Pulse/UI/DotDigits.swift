import SwiftUI

/// Five-by-seven dot-matrix digits, matching the web dashboard's glyphs.
struct DotDigits: View {
    var text: String
    var pitch: CGFloat = 14
    var color: Color = .white
    var dim = false

    private static let glyphs: [Character: [String]] = [
        "0": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
        "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
        "2": ["01110", "10001", "00001", "00010", "00100", "01000", "11111"],
        "3": ["11110", "00001", "00001", "01110", "00001", "00001", "11110"],
        "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"],
        "5": ["11111", "10000", "10000", "11110", "00001", "10001", "01110"],
        "6": ["01110", "10000", "10000", "11110", "10001", "10001", "01110"],
        "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
        "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"],
        "9": ["01110", "10001", "10001", "01111", "00001", "00001", "01110"],
        "-": ["00000", "00000", "00000", "01110", "00000", "00000", "00000"],
    ]

    var body: some View {
        HStack(spacing: pitch * 0.86) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, character in
                glyph(character)
            }
        }
        .accessibilityHidden(true)
    }

    private func glyph(_ character: Character) -> some View {
        let rows = Self.glyphs[character] ?? Self.glyphs["-"]!
        let dot = pitch * 0.84
        return VStack(spacing: pitch - dot) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: pitch - dot) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        Circle()
                            .fill(cell == "1" ? (dim ? color.opacity(0.5) : color) : .clear)
                            .frame(width: dot, height: dot)
                            .shadow(color: cell == "1" && !dim ? color.opacity(0.35) : .clear, radius: pitch * 0.45)
                    }
                }
            }
        }
    }
}
