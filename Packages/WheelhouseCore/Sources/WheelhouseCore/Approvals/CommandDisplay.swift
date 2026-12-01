import Foundation

public struct DisplayCommand: Equatable, Sendable {
    public var text: String            // safe to render; newlines kept as "\n"
    public var oneLine: String         // "\n" shown as " ⏎ "
    public var lineCount: Int
    public var nonASCIICount: Int      // visible non-ASCII scalars (homoglyph warning)
    public var hadHiddenCharacters: Bool
    public var clippedScalars: Int     // 0 unless the .review flavour clipped it
}

/// Pure rendering helper. Never used for matching, echoing or storing (I9).
public enum CommandDisplay {
    public enum Flavour { case approve, review }   // approve: never clipped; review: clipped at 8192 scalars
    public static let reviewLimit = 8192

    /// One-line cwd for display: control and hidden scalars become ⟦U+XXXX⟧ tokens.
    public static func sanitizeCwd(_ raw: String) -> String {
        raw.unicodeScalars.map { $0.value < 0x20 || $0.value == 0x7F || ApprovalRules.isInvisible($0) ? "⟦U+" + String(format: "%04X", $0.value) + "⟧" : String($0) }.joined()
    }

    public static func sanitize(_ raw: String, flavour: Flavour) -> DisplayCommand {
        // 1. normalise CRLF / CR (on scalars: Character-level "\r\n" is one grapheme)
        var scalars = [Unicode.Scalar](); scalars.reserveCapacity(raw.unicodeScalars.count)
        var prevCR = false
        for s in raw.unicodeScalars {
            if s == "\r" { scalars.append("\n"); prevCR = true; continue }
            if s == "\n" && prevCR { prevCR = false; continue }
            prevCR = false; scalars.append(s)
        }
        var clipped = 0
        if flavour == .review, scalars.count > reviewLimit { clipped = scalars.count - reviewLimit; scalars.removeLast(clipped) }

        // 2. map; each element is (rendered, kind) so the trailing run can be re-rendered with markers
        var hidden = false, nonASCII = 0, lines = 1
        var out = [String](); out.reserveCapacity(scalars.count)
        for s in scalars {
            switch s.value {
            case 0x0A: lines += 1; out.append("\n")
            case 0x09: out.append("\t")
            case 0..<0x20: out.append(String(Unicode.Scalar(0x2400 + s.value) ?? "?"))
            case 0x7F: out.append("\u{2421}")
            default:
                if ApprovalRules.isInvisible(s) {
                    hidden = true
                    out.append("⟦U+" + String(format: "%04X", s.value) + "⟧")
                } else {
                    if s.value > 0x7F { nonASCII += 1 }
                    out.append(String(s))
                }
            }
        }
        // 3. mark the trailing run of space / tab / newline
        var i = out.count
        while i > 0, out[i - 1] == " " || out[i - 1] == "\t" || out[i - 1] == "\n" { i -= 1 }
        for j in i..<out.count { out[j] = out[j] == " " ? "␣" : out[j] == "\t" ? "⇥" : "⏎" }
        let text = out.joined()
        return DisplayCommand(text: text, oneLine: text.replacingOccurrences(of: "\n", with: " ⏎ "), lineCount: lines,
                              nonASCIICount: nonASCII, hadHiddenCharacters: hidden, clippedScalars: clipped)
    }
}
