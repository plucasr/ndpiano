import SwiftUI

/// One Hammond-style drawbar: pulled DOWN from 0 (in) to 8 (full out), with
/// the classic handle colors. Drag anywhere on it; positions snap to 0…8.
struct DrawbarView: View {
    @Binding var value: Int
    let footage: String
    let handle: Color
    /// Black handles get a light outline so they read on the dark panel.
    var outlined = false

    private let height: CGFloat = 104

    var body: some View {
        VStack(spacing: 3) {
            Text("\(value)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(value == 0 ? NordColor.subtext : NordColor.text)
            GeometryReader { geo in
                let travel = geo.size.height - 16
                let y = 8 + travel * CGFloat(value) / 8
                ZStack(alignment: .top) {
                    // Slot with the 1…8 tick marks.
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.black.opacity(0.4))
                        .frame(width: 8)
                    ForEach(1...8, id: \.self) { i in
                        Rectangle()
                            .fill(NordColor.subtext.opacity(0.35))
                            .frame(width: 14, height: 1)
                            .position(x: geo.size.width / 2, y: 8 + travel * CGFloat(i) / 8)
                    }
                    // Pulled-out shaft.
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 6, height: max(0, y - 4))
                        .position(x: geo.size.width / 2, y: max(0, y - 4) / 2 + 2)
                    // Handle.
                    RoundedRectangle(cornerRadius: 3)
                        .fill(handle)
                        .overlay(RoundedRectangle(cornerRadius: 3)
                            .stroke(outlined ? Color.white.opacity(0.5) : Color.black.opacity(0.3), lineWidth: 1))
                        .frame(width: 20, height: 14)
                        .position(x: geo.size.width / 2, y: y)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { g in
                        let pos = Int(((g.location.y - 8) / travel * 8).rounded())
                        let next = min(8, max(0, pos))
                        if next != value { value = next }
                    }
                )
            }
            .frame(width: 24, height: height)
            Text(footage)
                .font(NordFont.font(7, weight: .medium))
                .foregroundStyle(NordColor.subtext)
                .fixedSize()
        }
    }
}

extension DrawbarView {
    /// Footage labels, left to right.
    static let footages = ["16′", "5⅓′", "8′", "4′", "2⅔′", "2′", "1⅗′", "1⅓′", "1′"]

    /// B3 handle colors: brown sub-octaves, white octaves, black mutations.
    static func handle(for index: Int) -> (color: Color, outlined: Bool) {
        switch index {
        case 0, 1: (Color(red: 0.52, green: 0.30, blue: 0.18), false)
        case 2, 3, 5, 8: (Color(white: 0.92), false)
        default: (Color(white: 0.08), true)
        }
    }
}
