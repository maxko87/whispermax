import Foundation

/// Checks the swaps the screen words made, and undoes any that lose part of what was said: a
/// screen word that is only a piece of the words heard ("northwind.io" becoming "Northwind",
/// "EastsideHelps" becoming "Eastside"), or a number ("16-week" becoming "two-week").
public enum ScreenWordGuard {
    public static func keep(heard: String, checked: String) -> String {
        let a = heard.split(separator: " ").map(String.init), b = checked.split(separator: " ").map(String.init)
        guard a != b, a.count <= 600, b.count <= 600 else { return a == b ? checked : heard }
        // Line the two up word by word (most words are the same), then look at each changed stretch.
        var cost = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count, through: 0, by: -1) {
            for j in stride(from: b.count, through: 0, by: -1) {
                if i == a.count || j == b.count { cost[i][j] = (a.count - i) + (b.count - j) }
                else if a[i] == b[j] { cost[i][j] = cost[i + 1][j + 1] }
                else { cost[i][j] = 1 + min(cost[i + 1][j], cost[i][j + 1]) }
            }
        }
        var out: [String] = [], i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] { out.append(a[i]); i += 1; j += 1; continue }
            // A changed stretch: as far as the next word both share.
            var oldPart: [String] = [], newPart: [String] = []
            while i < a.count || j < b.count {
                if i < a.count, j < b.count, a[i] == b[j], cost[i][j] == cost[i + 1][j + 1] { break }
                if j == b.count || (i < a.count && cost[i + 1][j] <= cost[i][j + 1]) { oldPart.append(a[i]); i += 1 }
                else { newPart.append(b[j]); j += 1 }
            }
            out += isLoss(old: oldPart.joined(separator: " "), new: newPart.joined(separator: " ")) ? oldPart : newPart
        }
        return out.joined(separator: " ")
    }

    /// The new words are only a piece of the old ones, or a number said was lost or changed.
    static func isLoss(old: String, new: String) -> Bool {
        func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let o = plain(old), n = plain(new)
        return n.isEmpty || (n.count < o.count && o.contains(n)) || o.filter(\.isNumber) != n.filter(\.isNumber)
    }
}
