enum MoveDirection {
    case left, right, up, down
    /// The first or last SVG: ⌘↑/⌘↓ and ⌥↑/⌥↓.
    case first, last
}

/// Arrow-key movement in the sectioned grid: one SVG left or right, one row up or down, crossing into
/// the previous or next folder section at the edges. Positions are (section, index in section).
enum GridNavigation {
    static func move(
        _ direction: MoveDirection, from position: (section: Int, index: Int), counts: [Int], columns: Int
    ) -> (section: Int, index: Int) {
        var (s, i) = position
        let count = counts[s]
        switch direction {
        case .first:
            (s, i) = (0, 0)
        case .last:
            s = counts.count - 1
            i = counts[s] - 1
        case .left:
            if i > 0 { i -= 1 } else if s > 0 { s -= 1; i = counts[s] - 1 }
        case .right:
            if i < count - 1 { i += 1 } else if s < counts.count - 1 { s += 1; i = 0 }
        case .up:
            if i >= columns {
                i -= columns
            } else if s > 0 {
                s -= 1
                i = min((counts[s] - 1) / columns * columns + i, counts[s] - 1)  // same column, last row
            }
        case .down:
            if i + columns < count {
                i += columns
            } else if i / columns < (count - 1) / columns {
                i = count - 1  // the row below is shorter
            } else if s < counts.count - 1 {
                s += 1
                i = min(i % columns, counts[s] - 1)  // same column, first row
            }
        }
        return (s, i)
    }
}
