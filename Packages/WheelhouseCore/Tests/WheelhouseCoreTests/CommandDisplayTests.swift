import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m5.md 1.2 "Display sanitisation" and I9.

private func d(_ s: String, _ f: CommandDisplay.Flavour = .approve) -> DisplayCommand { CommandDisplay.sanitize(s, flavour: f) }

@Suite struct CommandDisplayTests {
    @Test func plainAsciiIsUntouched() {
        let r = d("ls -la")
        #expect(r.text == "ls -la" && r.oneLine == "ls -la" && r.lineCount == 1)
        #expect(r.nonASCIICount == 0 && !r.hadHiddenCharacters && r.clippedScalars == 0)
    }

    @Test func bidiOverrideShownAsToken() {
        let r = d("echo \u{202E}gpj.exe")
        #expect(r.text.contains("⟦U+202E⟧"))
        #expect(!r.text.unicodeScalars.contains("\u{202E}"))
        #expect(r.hadHiddenCharacters)
        for cp in [0x202A, 0x202B, 0x202C, 0x202D, 0x2066, 0x2067, 0x2068, 0x2069, 0x200E, 0x200F, 0x061C] {
            let x = d("a" + String(Unicode.Scalar(cp)!) + "b")
            #expect(x.text == "a⟦U+" + String(format: "%04X", cp) + "⟧b", "U+\(String(cp, radix: 16))")
            #expect(x.hadHiddenCharacters)
        }
    }

    @Test func zeroWidthAndBomShownAsToken() {
        #expect(d("a\u{200B}b").text == "a⟦U+200B⟧b")
        #expect(d("a\u{200D}b").text == "a⟦U+200D⟧b")
        #expect(d("a\u{FEFF}b").text == "a⟦U+FEFF⟧b")
        #expect(d("a\u{00AD}b").text == "a⟦U+00AD⟧b")   // soft hyphen
        #expect(d("a\u{2028}b").text == "a⟦U+2028⟧b")   // Zl
        #expect(d("a\u{2029}b").text == "a⟦U+2029⟧b")   // Zp
        #expect(d("a\u{0085}b").text == "a⟦U+0085⟧b")   // C1
        #expect(d("a\u{E000}b").text == "a⟦U+E000⟧b")   // Co
        #expect(d("a\u{FEFF}b").hadHiddenCharacters)
        #expect(!d("abc").hadHiddenCharacters)
    }

    @Test func controlCharsBecomeControlPictures() {
        #expect(d("a\u{1}b").text == "a\u{2401}b")
        #expect(d("a\u{1B}b").text == "a\u{241B}b")   // ESC
        #expect(d("a\u{0}b").text == "a\u{2400}b")    // NUL
        #expect(d("a\u{7F}b").text == "a\u{2421}b")   // DEL
        #expect(d("a\u{7}b").text == "a\u{2407}b")    // BEL
        // none of the raw controls survive
        let all = String(String.UnicodeScalarView((0..<0x20).compactMap { Unicode.Scalar($0) }.filter { $0 != "\n" && $0 != "\t" && $0 != "\r" }))
        let r = d("x" + all + "x")
        #expect(r.text.unicodeScalars.allSatisfy { $0.value >= 0x20 || $0 == "\n" || $0 == "\t" })
    }

    @Test func crlfNormalisedNewlinesKept() {
        #expect(d("a\r\nb").text == "a\nb")
        #expect(d("a\rb").text == "a\nb")
        #expect(d("a\nb").text == "a\nb")
        #expect(d("a\r\n\r\nb").text == "a\n\nb")
        #expect(d("a\r\nb\rc\nd").lineCount == 4)
        #expect(d("a\tb").text == "a\tb")
        #expect(d("one").lineCount == 1)
    }

    @Test func trailingWhitespaceMarked() {
        #expect(d("ls ").text == "ls␣")
        #expect(d("ls  ").text == "ls␣␣")
        #expect(d("ls\t").text == "ls⇥")
        #expect(d("ls\n").text == "ls⏎")
        #expect(d("ls \t\n").text == "ls␣⇥⏎")
        #expect(d("a b").text == "a b", "inner spaces stay literal")
        #expect(d("a \nb").text == "a \nb", "only the trailing run is marked")
    }

    @Test func nonASCIICounted() {
        #expect(d("echo caf\u{E9}").nonASCIICount == 1)
        #expect(d("ｅｃｈｏ").nonASCIICount == 4)
        #expect(d("echo hi").nonASCIICount == 0)
        // hidden characters are tokens, not counted as visible non-ASCII
        #expect(d("a\u{200B}b").nonASCIICount == 0)
        // Cyrillic homoglyph
        #expect(d("\u{0440}m -rf").nonASCIICount == 1)
    }

    @Test func reviewClipsAt8192WithCount() {
        let raw = String(repeating: "a", count: 8192 + 100)
        let r = d(raw, .review)
        #expect(r.clippedScalars == 100)
        #expect(r.text.unicodeScalars.count <= 8192 + 8)   // clip marker allowance
        let exact = d(String(repeating: "a", count: 8192), .review)
        #expect(exact.clippedScalars == 0)
        #expect(d("short", .review).clippedScalars == 0)
    }

    @Test func approveNeverClipsFourKiB() {
        let raw = String(repeating: "x", count: 4096)
        let r = d(raw, .approve)
        #expect(r.clippedScalars == 0 && r.text == raw)
        let big = String(repeating: "y", count: 20_000)
        #expect(d(big, .approve).clippedScalars == 0, "approve flavour is never clipped")
        #expect(d(big, .approve).text.unicodeScalars.count >= 20_000)
    }

    @Test func sanitizeDoesNotMutateRawInput() {
        // I9: value semantics; and the raw is only ever read. Hostile input stays byte-identical.
        let raw = "echo \u{202E}x\u{200B}\r\n\u{1}y \u{85}"
        let before = Array(raw.utf8)
        _ = d(raw, .approve); _ = d(raw, .review)
        #expect(Array(raw.utf8) == before)
        // the sanitised text differs from raw (so a caller echoing text instead of raw would be caught by wheelhoused's byte compare)
        #expect(!d(raw).text.utf8.elementsEqual(raw.utf8))
    }

    @Test func oneLineJoinsLines() {
        #expect(d("a\nb\nc").oneLine == "a ⏎ b ⏎ c")
        #expect(d("a\r\nb").oneLine == "a ⏎ b")
        #expect(d("single").oneLine == "single")
        #expect(!d("a\nb\nc").oneLine.contains("\n"))
        #expect(d("a\nb").text == "a\nb", "text keeps real newlines")
    }
}
