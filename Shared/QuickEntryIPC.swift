import Foundation

enum QuickEntryReply: Equatable {
    case added
    case failed(String)
}

enum QuickEntryMessage {
    nonisolated(unsafe) static let portName = "com.ttscoff.StandOut.quickentry" as CFString
    nonisolated(unsafe) static let helperPortName = "com.ttscoff.StandOut.QuickEntry.control" as CFString

    static func encodeSubmission(_ text: String, id: String) -> Data {
        (try? JSONEncoder().encode(["text": text, "id": id])) ?? Data()
    }

    static func decodeSubmission(_ data: Data) -> (text: String, id: String?)? {
        guard let object = try? JSONDecoder().decode([String: String].self, from: data),
              let text = object["text"] else {
            return nil
        }
        return (text, object["id"])
    }

    static func encodeCancellation(_ id: String) -> Data {
        (try? JSONEncoder().encode(["cancel": id])) ?? Data()
    }

    static func decodeCancellation(_ data: Data) -> String? {
        (try? JSONDecoder().decode([String: String].self, from: data))?["cancel"]
    }

    static func encodeReply(_ reply: QuickEntryReply) -> Data {
        switch reply {
        case .added:
            return (try? JSONEncoder().encode(["status": "added"])) ?? Data()
        case .failed(let message):
            return (try? JSONEncoder().encode(["status": "failed", "message": message])) ?? Data()
        }
    }

    static func decodeReply(_ data: Data?) -> QuickEntryReply {
        guard let data,
              let object = try? JSONDecoder().decode([String: String].self, from: data) else {
            return .failed("StandOut didn't respond.")
        }
        if object["status"] == "added" { return .added }
        return .failed(object["message"] ?? "The task wasn't added.")
    }
}
