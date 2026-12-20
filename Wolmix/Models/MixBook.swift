import Foundation

struct MixSnapshot: Codable, Equatable {
    var volumes: [String: Float] = [:]
    var mutes: [String: Bool] = [:]
    var boosts: [String: Float] = [:]
    var curves: [String: EQSettings] = [:]
    var correction: AutoEQSelection?
    var manual: AutoEQProfile?
    var manualEnabled = false
}

struct MixSlot: Codable, Identifiable {
    var id = UUID()
    var name: String
    var mix = MixSnapshot()
}

struct MixBook: Codable {
    var devices: [String: [MixSlot]] = [:]
    var selected: [String: UUID] = [:]
    var current: String?

    func active(_ uid: String) -> MixSlot? {
        devices[uid]?.first { $0.id == selected[uid] }
    }

    mutating func capture(_ mix: MixSnapshot) {
        guard let uid = current, let index = devices[uid]?.firstIndex(where: { $0.id == selected[uid] }) else { return }
        devices[uid]?[index].mix = mix
    }

    mutating func switchTo(_ uid: String, id: UUID? = nil, live: MixSnapshot, initial: MixSnapshot) -> MixSnapshot? {
        guard !uid.isEmpty else { return nil }
        if let id, devices[uid]?.contains(where: { $0.id == id }) != true { return nil }
        if current == uid, id == nil || id == selected[uid] { return nil }
        capture(live)
        if devices[uid]?.isEmpty != false {
            let slot = MixSlot(name: "Default", mix: current == nil ? live : initial)
            devices[uid] = [slot]
            selected[uid] = slot.id
        }
        current = uid
        if let id { selected[uid] = id }
        if active(uid) == nil { selected[uid] = devices[uid]?.first?.id }
        return active(uid)?.mix
    }

    mutating func duplicate(_ name: String, live: MixSnapshot) -> UUID? {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uid = current, !label.isEmpty, label.count <= 64,
              devices[uid]?.contains(where: { $0.name.lowercased() == label.lowercased() }) == false else { return nil }
        let slot = MixSlot(name: label, mix: live)
        devices[uid]?.append(slot)
        return slot.id
    }
}
