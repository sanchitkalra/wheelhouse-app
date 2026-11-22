import Testing
@testable import HelmCore
@Test func moduleLoads() { #expect(HelmCoreModule.name == "HelmCore") }
