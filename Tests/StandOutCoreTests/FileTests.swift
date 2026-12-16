import Testing
@testable import StandOutCore

@Test func rawFileIsNotWritten() {
    let file = openFile("Home:\n    - Alpha\n")
    let attempt = save(file: file) { _ in
        Issue.record("writer should not be called")
    }
    #expect(attempt.written == false)
    #expect(attempt.error == nil)
}

@Test func failedWriteKeepsTheErrorAndDoesNotClaimSuccess() {
    let file = openFile(newDocumentText)
    struct Boom: Error {}
    let attempt = save(file: file) { _ in throw Boom() }
    #expect(attempt.written == false)
    #expect(attempt.error != nil)
}

@Test func diskChangeReloadsOnlyWhenClean() {
    #expect(resolveDiskChange(hasUnsavedEdits: false) == .reload)
    #expect(resolveDiskChange(hasUnsavedEdits: true) == .keep)
}
