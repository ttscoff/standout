import Testing
@testable import StandOutCore

private func lines(_ rows: [String]) -> String {
    rows.joined(separator: "\n") + "\n"
}

@Test func roundTripsNotebooksPagesNotesAndUnknownTags() throws {
    let text = lines([
        "Home:",
        "\tPage 1 @dismissed(2026-12-16):",
        "\t\t- Think about the export flow @dismissed(2026-12-16)",
        "\t\t- Email Dana about the license @done(2026-12-15)",
        "\t\t\tShe asked about the renewal.",
        "\tPage 2:",
        "\t\t- Clear email",
        "",
        "\t\t- Write the release notes @waiting(Dana)",
        "\tPage 3 @open:",
        "\t\t- Call the accountant @added(2026-12-16)",
        "\t\t- Email dana@example.com"
    ])
    let file = parseTaskPaper(text)
    let document = try #require(file.document)
    #expect(serialize(document) == text)
}

@Test func spaceIndentedFileStaysRaw() {
    let text = "Home:\n    - Alpha\n"
    let file = parseTaskPaper(text)
    #expect(file.document == nil)
    #expect(writeBack(file) == nil)
    if case .raw(let raw) = file.body {
        #expect(raw == text)
    } else {
        Issue.record("expected raw text")
    }
}

@Test func newDocumentTextRoundTrips() throws {
    let document = try #require(parseTaskPaper(newDocumentText).document)
    #expect(serialize(document) == newDocumentText)
    #expect(openPageLimit == 30)
}
