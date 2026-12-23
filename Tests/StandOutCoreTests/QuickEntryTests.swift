import Testing
@testable import StandOutCore

private func entryLines(_ rows: [String]) -> String {
    rows.joined(separator: "\n") + "\n"
}

private func entryDocument(_ text: String) throws -> Document {
    try #require(openFile(text).document)
}

@Test func quickEntryAddsOneTaskAtTheEndOfTheOpenPage() throws {
    var document = try entryDocument(entryLines([
        "Home:",
        "\tPage 1:",
        "\t\t- Old",
        "\tPage 2 @open:",
        "\t\t- Alpha",
        "Work:",
        "\tPage 1 @open:",
        "\t\t- Other"
    ]))
    let home = notebooks(in: document)[0]
    document = quickEntry("Call Sam", notebook: home.name, notebookID: home.id, in: document)
    let pages = pages(of: notebooks(in: document)[0])
    #expect(directTasks(of: pages[0]).map(\.text) == ["Old"])
    #expect(directTasks(of: pages[1]).map(\.text) == ["Alpha", "Call Sam"])
    #expect(directTasks(of: StandOutCore.pages(of: notebooks(in: document)[1])[0]).map(\.text) == ["Other"])
}

@Test func quickEntryIgnoresBlankText() throws {
    let document = try entryDocument(entryLines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let home = notebooks(in: document)[0]
    let result = quickEntry("  \n ", notebook: home.name, notebookID: home.id, in: document)
    #expect(result == document)
}

@Test func quickEntryAddsAPlainListAndTaskPaperNotes() throws {
    var document = try entryDocument(entryLines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let home = notebooks(in: document)[0]
    document = quickEntry("Milk\nEggs", notebook: home.name, notebookID: home.id, in: document)
    document = quickEntry("- Bread\n\tWhole wheat", notebook: home.name, notebookID: home.id, in: document)
    let tasks = directTasks(of: pages(of: notebooks(in: document)[0])[0])
    #expect(tasks.map(\.text) == ["Alpha", "Milk", "Eggs", "Bread"])
    #expect(serialize(document).contains("\t\t\tWhole wheat"))
}

@Test func quickEntryPastThirtyTasksStartsTheNextPage() throws {
    var rows = ["Home:", "\tPage 1 @open:"]
    for number in 1...29 {
        rows.append("\t\t- Task \(number)")
    }
    var document = try entryDocument(entryLines(rows))
    let home = notebooks(in: document)[0]
    document = quickEntry("Fits\nOverflow", notebook: home.name, notebookID: home.id, in: document)
    let pages = pages(of: notebooks(in: document)[0])
    #expect(pages.map(\.name) == ["Page 1", "Page 2"])
    #expect(directTasks(of: pages[0]).count == 30)
    #expect(directTasks(of: pages[0]).last?.text == "Fits")
    #expect(directTasks(of: pages[1]).map(\.text) == ["Overflow"])
    #expect(hasTag(pages[1].tags, "open"))
}
