import Testing

@testable import SayingTypeCore

@Test func coreIsLinkable() {
    #expect(!SayingTypeCore.version.isEmpty)
}
