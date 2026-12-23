import Foundation
import ServiceManagement

enum QuickEntryLoginItem {
    static let identifier = "com.ttscoff.StandOut.QuickEntry"

    static var service: SMAppService {
        SMAppService.loginItem(identifier: identifier)
    }

    static func apply(enabled: Bool) {
        do {
            if enabled {
                if service.status != .enabled {
                    try service.register()
                }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            NSLog("Quick Entry login item: \(error.localizedDescription)")
        }
    }
}
