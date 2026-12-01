import Testing
@testable import WheelhouseCore

@Test func sampleRoundTripsAndIsIdempotent() throws {
    let store = try WheelhouseStore(path: nil)
    try store.loadSampleData(now: 1_000_000)
    try store.loadSampleData(now: 1_000_000)
    #expect(try store.sidebarSnapshot(now: 1_000_000) == SidebarSnapshot.sample(now: 1_000_000).zeroingWatchers())
}
