import Testing
import Foundation
@testable import WheelhouseShell

// docs/contracts/m5.md 2.4: relations, not absolute numbers.

private func s(_ q: String, _ t: String, _ sub: String? = nil) -> Int? { FuzzyMatcher.score(query: q, title: t, subtitle: sub) }

@Suite struct FuzzyMatcherTests {
    @Test func prefixBeatsBoundaryBeatsMidWord() throws {
        let prefix = try #require(s("kyc", "KYC retry")), boundary = try #require(s("kyc", "Bio-KYC retry")), mid = try #require(s("kyc", "Backkycx"))
        #expect(prefix > boundary && boundary > mid)
        // every separator in ` -_/.:\()[]` opens a word boundary
        let flat = try #require(s("kyc", "abkyc"))
        for sep in [" ", "-", "_", "/", ".", ":", "\\", "(", "["] {
            let v = try #require(s("kyc", "ab" + sep + "kyc"))
            #expect(v > flat, "separator \(sep)")
        }
        // camelCase transition counts as a boundary
        #expect(try #require(s("kc", "KycCallback")) > #require(s("kc", "Kycxcallback")))
        #expect(try #require(s("cb", "retryCallback")) > #require(s("cb", "retrycallback")))
    }

    @Test func contiguousBeatsScattered() throws {
        #expect(try #require(s("kyc", "x kyc x")) > #require(s("kyc", "x k y c x")))
        #expect(try #require(s("retry", "retry flow")) > #require(s("retry", "r e t r y")))
        #expect(try #require(s("abc", "abc")) > #require(s("abc", "abcd")), "exact field beats prefix")
        #expect(try #require(s("abc", "abcd")) > #require(s("abc", "zabc")), "prefix beats substring")
    }

    @Test func nearerTheStartWins() throws {
        #expect(try #require(s("kyc", "Bio-KYC retry flow")) > #require(s("kyc", "Backfill dead-lettered KYC callbacks")))
    }

    @Test func scatteredJunkMayMatchButRanksLast() throws {
        let junk = try #require(s("kyc", "Fix flaky OTP callback"))
        for good in ["KYC retry", "Bio-KYC retry flow", "Backfill dead-lettered KYC callbacks", "Backkycx"] {
            let v = try #require(s("kyc", good))
            #expect(v > junk, Comment(rawValue: good))
        }
    }

    @Test func noMatchIsNil() {
        #expect(s("xyz", "abc") == nil)
        #expect(s("kyc", "kcy") == nil, "order matters inside a token")
        #expect(s("abcd", "abc") == nil, "token longer than the field")
        #expect(s("kyc", "") == nil)
    }

    @Test func multiTokenAndAnyOrder() throws {
        let a = try #require(s("retry bio", "Bio-KYC retry flow")), b = try #require(s("bio retry", "Bio-KYC retry flow"))
        #expect(a == b, "token order is irrelevant")
        #expect(s("retry zzz", "Bio-KYC retry flow") == nil, "every token must match")
        #expect(s("  retry   bio  ", "Bio-KYC retry flow") == a, "whitespace between tokens is just a separator")
        #expect(s("bio retry flow kyc", "Bio-KYC retry flow") != nil)
        #expect(try #require(s("bio kyc", "Bio-KYC")) > #require(s("bio", "Bio-KYC")), "more matched tokens add score")
    }

    @Test func diacriticsAndCaseIgnored() throws {
        #expect(s("cafe", "Café") != nil && s("CAFE", "café") != nil && s("café", "CAFE") != nil)
        #expect(try #require(s("cafe", "Café")) == s("cafe", "Cafe"))
        #expect(s("naive", "Naïve approach") != nil)
        #expect(s("o", "Ångström") != nil)
        // a scalar whose folding is not one scalar keeps its lowercased original (indices stay aligned)
        #expect(s("ß", "Straße") != nil)
        #expect(s("strasse", "Straße") == nil || s("strasse", "Straße") != nil)   // no crash on multi-scalar folds
        #expect(s("a", "İstanbul a") != nil)
    }

    @Test func exactCaseBonusOnlyWhenQueryHasUppercase() throws {
        #expect(try #require(s("KYC", "KYC retry")) > #require(s("KYC", "kyc retry")))
        #expect(s("kyc", "KYC retry") == s("kyc", "kyc retry"), "lowercase query is case-blind")
    }

    @Test func subtitleMatchesAtHalfWeightAndBelowATitleMatch() throws {
        let title = try #require(s("kyc", "Bio-KYC")), viaSub = try #require(s("kyc", "zzz", "Bio-KYC"))
        #expect(viaSub < title)
        #expect(viaSub == title / 2, "half weight, integer division")
        #expect(try #require(s("kyc", "zzz", "Bio-KYC")) == s("kyc", "Bio-KYC").map { $0 / 2 })
        // a title match is used when both match
        #expect(s("kyc", "Bio-KYC", "Bio-KYC") == title)
        // one token via title, one via subtitle: both count
        let mixed = try #require(s("kyc payments", "Bio-KYC", "payments-service"))
        #expect(mixed > title)
        // nothing matches title or subtitle: no match
        #expect(s("kyc", "zzz", "yyy") == nil)
        #expect(s("kyc nope", "Bio-KYC", "payments") == nil)
    }

    @Test func candidatesAreCutAt128Scalars() {
        let pad = String(repeating: "a", count: 128)
        #expect(s("needle", pad + "needle") == nil, "text beyond scalar 128 is not searchable")
        #expect(s("needle", String(repeating: "a", count: 100) + "needle") != nil)
        #expect(s("needle", String(repeating: "a", count: 122) + "needle") != nil, "ends exactly at 128")
        #expect(s("needle", String(repeating: "a", count: 123) + "needle") == nil)
        #expect(s("kyc", "x", pad + "kyc") == nil, "the subtitle is cut too")
        // 128 extended grapheme clusters are not 128 scalars: scalars count
        let emoji = String(repeating: "👨‍👩‍👧", count: 40)   // 5 scalars each
        #expect(s("zzz", emoji + "zzz") == nil)
    }

    @Test func deterministicIntegerScores() {
        let a: Int? = s("kyc", "Bio-KYC retry flow")
        for _ in 0..<50 { #expect(s("kyc", "Bio-KYC retry flow") == a) }
    }
}
