import Foundation
import Testing
@testable import Plasma

@Suite struct SingleInstanceTests {
    @Test func onlyOneHandleOwnsTheHistoryUntilClosed() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = try #require(try SingleInstance.claim(in: dir))
        #expect(try SingleInstance.claim(in: dir) == nil)
        try first.close()
        #expect(try SingleInstance.claim(in: dir) != nil)
    }

    @Test func unusableLockFileIsAnError() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".lock"), withIntermediateDirectories: true)
        #expect(throws: POSIXError.self) { try SingleInstance.claim(in: dir) }
    }
}
