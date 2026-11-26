import Foundation

/// A tiny retry helper.
struct Retry {
    var attempts = 3
    func run(_ work: () throws -> Int) -> Int? {
        for n in 1...attempts {
            if let v = try? work() { return v }   // keyword, string and number below
            print("attempt \(n) of 3 failed")
        }
        return nil
    }
}
