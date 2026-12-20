import Foundation

struct PluginSlot: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    let format: String
    let identifier: String
    let name: String
    var state = Data()
    var bypassed = false
}
