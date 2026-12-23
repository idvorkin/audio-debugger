import BugKit
import Foundation
import Testing

@testable import AudioCore

// Story 006: a report that did not reach the disk says so. BugKit's real writer, over a made-up folder.

private func save(in root: URL, extraFiles: BugExtraFiles? = nil) async -> ReportSave.Outcome {
    let check = ReportSave()
    let info = BugAppInfo(app: "Test", bundle: "test", build: "1", commit: "abc", device: "test")
    let writer = BugReportWriter(store: BugStore(documents: root), info: info, logger: check.logger { _, _ in })
    _ = await writer.save(
        note: "hiss", screen: "live", context: [:], screenshotPNG: nil, log: nil, extraFiles: extraFiles)
    return check.outcome
}

private func temporary() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("report-save-\(UUID().uuidString)")
}

@Test func aReportOnDiskIsSaved() async {
    let root = temporary()
    #expect(await save(in: root) == .saved)
}

@Test func aReportThatReachedNothingIsLost() async throws {
    let file = temporary()  // a file where the folder should be: every write fails, as on a full disk
    try Data().write(to: file)
    guard case .lost(let why) = await save(in: file) else {
        Issue.record("a report that is not on disk was called saved")
        return
    }
    #expect(!why.isEmpty)
}

@Test func aReportWithoutItsSoundSaysSo() async {
    struct NoSound: Error {}
    let outcome = await save(in: temporary(), extraFiles: { _ in throw NoSound() })
    guard case .incomplete(let why) = outcome else {
        Issue.record("got \(outcome)")
        return
    }
    #expect(why.contains("NoSound"))
}
