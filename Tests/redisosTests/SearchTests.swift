import Testing
@testable import redisos

@Test func keySearch() {
    #expect(Scan.matchPattern("01e460d9c20367a3") == "*01e460d9c20367a3*")
    #expect(Scan.matchPattern("") == "*")
    for glob in ["redisos:demo:*", "*orders", "key:?", "key:[12]"] {
        #expect(Scan.matchPattern(glob) == glob)
    }
}
