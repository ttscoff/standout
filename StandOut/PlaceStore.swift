import Foundation
import StandOutCore

enum PlaceStore {
    static func fileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StandOut", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("places.json")
    }

    static func load(path: String) -> ReviewState? {
        guard let data = try? Data(contentsOf: fileURL()),
              let map = try? JSONDecoder().decode([String: ReviewState].self, from: data) else { return nil }
        return map[path]
    }

    static func save(path: String, state: ReviewState) {
        let url = fileURL()
        var map = (try? Data(contentsOf: url)).flatMap {
            try? JSONDecoder().decode([String: ReviewState].self, from: $0)
        } ?? [:]
        map[path] = state
        guard let data = try? JSONEncoder().encode(map) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
