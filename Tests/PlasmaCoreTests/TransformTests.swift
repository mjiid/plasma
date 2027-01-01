import Testing
@testable import PlasmaCore

@Suite struct TransformTests {
    @Test func jsonTidiedWithKeysInOrder() {
        #expect(Transform.jsonPretty.apply(#"{"b":1,"a":[1,2],"e":{}}"#) == "{\n  \"b\": 1,\n  \"a\": [\n    1,\n    2\n  ],\n  \"e\": {}\n}")
        #expect(Transform.jsonCompact.apply("{\n \"b\" : 1 ,\n \"s\": \"a b\"\n}") == #"{"b":1,"s":"a b"}"#)
        #expect(Transform.jsonPretty.apply("{not json") == nil)
    }

    @Test func textChanges() {
        #expect(Transform.trim.apply("  a  \n\n\n  b \n") == "a  \n\n\n  b")
        #expect(Transform.upper.apply("abc") == "ABC" && Transform.title.apply("hello world") == "Hello World")
        #expect(Transform.urlEncode.apply("a b&c") == "a%20b%26c" && Transform.urlDecode.apply("a+b%26c") == "a b&c")
        #expect(Transform.base64Encode.apply("hi") == "aGk=" && Transform.base64Decode.apply("aGk") == "hi")
    }

    @Test func onlyFittingTransformsOffered() {
        let json = Transform.offered(for: #"{"name":"Plasma","version":"0.1"}"#, isLink: false).map(\.0)
        #expect(json.contains(.jsonPretty) && !json.contains(.upper) && !json.contains(.urlEncode))
        let link = Transform.offered(for: "https://x.com/?utm_source=a", isLink: true).map(\.0)
        #expect(!link.contains(.upper) && !link.contains(.base64Encode))
    }

    @Test func jsonStringsKeepCombiningMarks() {
        let s = "{\"k\":\"\u{301}a b\"}"
        #expect(Transform.respacedJSON(s, pretty: true) == "{\n  \"k\": \"\u{301}a b\"\n}")
    }

    @Test func offeredResultsAreWhatPastingGives() {
        let offered = Transform.offered(for: "hi\n", isLink: false)
        #expect(offered.first { $0.0 == .base64Encode }?.1 == Transform.base64Encode.apply("hi\n"))
        #expect(Transform.offered(for: "  hi  ", isLink: false).contains { $0.0 == .trim })
    }
}
