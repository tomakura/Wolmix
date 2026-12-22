import Foundation

struct MixSnapshot: Codable, Equatable {
    var volumes: [String: Float] = [:]
    var mutes: [String: Bool] = [:]
    var boosts: [String: Float] = [:]
    var curves: [String: EQSettings] = [:]
    var correction: AutoEQSelection?
    var manual: AutoEQProfile?
    var manualEnabled = false
    var eqAutoHeadroom: Bool?
    var speakerProtection: Bool?
    var outputGainDB: Float?
    var outputMuted: Bool?
    var bypass: Bool?
    var appManual: [String: AutoEQProfile]?
    var disabledManualApps: Set<String>?
    var appEffects: [String: [PluginSlot]]?
    var outputEffects: [PluginSlot]?

    var isEQAutoHeadroomEnabled: Bool { eqAutoHeadroom ?? true }
    var isSpeakerProtectionEnabled: Bool { speakerProtection ?? false }

    mutating func removeTemporaryApps() {
        volumes.removeTemporaryApps()
        boosts.removeTemporaryApps()
        mutes.removeTemporaryApps()
        curves.removeTemporaryApps()
        appManual?.removeTemporaryApps()
        disabledManualApps = disabledManualApps?.filter(isPersistentAppKey)
        appEffects?.removeTemporaryApps()
    }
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

    @discardableResult
    mutating func ensureOutput(_ uid: String, initial: MixSnapshot) -> Bool {
        guard !uid.isEmpty, devices[uid]?.isEmpty != false else { return false }
        let slot = MixSlot(name: "Default", mix: initial)
        devices[uid] = [slot]
        selected[uid] = slot.id
        return true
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

    private func validName(_ name: String, excluding id: UUID? = nil) -> String? {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uid = current, !label.isEmpty, label.count <= 64,
              label.rangeOfCharacter(from: .controlCharacters) == nil,
              devices[uid]?.contains(where: { $0.id != id && $0.name.lowercased() == label.lowercased() }) == false else { return nil }
        return label
    }

    mutating func rename(_ id: UUID, to name: String) -> Bool {
        guard let uid = current, let index = devices[uid]?.firstIndex(where: { $0.id == id }),
              let label = validName(name, excluding: id) else { return false }
        devices[uid]?[index].name = label
        return true
    }

    // Switch through AudioEngine first so the replacement is applied to live taps.
    mutating func removeInactive(_ id: UUID) -> Bool {
        guard let uid = current, let active = active(uid), active.id != id,
              let index = devices[uid]?.firstIndex(where: { $0.id == id }) else { return false }
        devices[uid]?.remove(at: index)
        return true
    }

    mutating func duplicate(_ name: String, live: MixSnapshot) -> UUID? {
        guard let uid = current, let label = validName(name) else { return nil }
        // Instance IDs also identify live plug-in editors. Never share an
        // editor with a copied profile playing on another output.
        func copySlots(_ slots: [PluginSlot]) -> [PluginSlot] {
            slots.map { slot in
                var copy = slot
                copy.id = UUID()
                return copy
            }
        }
        var copy = live
        copy.appEffects = live.appEffects?.mapValues(copySlots)
        copy.outputEffects = live.outputEffects.map(copySlots)
        let slot = MixSlot(name: label, mix: copy)
        devices[uid]?.append(slot)
        return slot.id
    }
}

struct MixArchive: Codable {
    var version = 1
    let name: String
    let mix: MixSnapshot

    func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var clean = mix
        clean.removeTemporaryApps()
        return try encoder.encode(MixArchive(version: version, name: name, mix: clean))
    }

    static func read(_ data: Data) throws -> Self {
        let archive = try JSONDecoder().decode(Self.self, from: data)
        let mix = archive.mix
        guard archive.version == 1,
              (-60...24).contains(mix.outputGainDB ?? 0),
              mix.volumes.values.allSatisfy({ (0...1).contains($0) }),
              mix.boosts.values.allSatisfy({ $0.isFinite && (1.0...4.0).contains($0) }),
              mix.curves.values.allSatisfy({ $0.bandGains.allSatisfy { abs($0) <= EQSettings.maxGainDB } }),
              !mix.manualEnabled || mix.manual != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var profiles = Array((mix.appManual ?? [:]).values)
        if let manual = mix.manual { profiles.append(manual) }
        for manual in profiles {
            guard (-24...24).contains(manual.preampDB),
                  manual.filters.allSatisfy({
                      (20...20000).contains($0.frequency) && abs($0.gainDB) <= 24 && (0.1...20).contains($0.q)
                  }) else { throw CocoaError(.fileReadCorruptFile) }
        }
        let chains = Array((mix.appEffects ?? [:]).values) + [mix.outputEffects ?? []]
        for chain in chains {
            guard Set(chain.map(\.id)).count == chain.count,
                  chain.allSatisfy({ ["AU", "VST3"].contains($0.format) && !$0.identifier.isEmpty }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return archive
    }
}

nonisolated func isPersistentAppKey(_ key: String) -> Bool {
    !key.isEmpty && !key.hasPrefix("session:") && !key.hasPrefix("name:")
}

extension Dictionary where Key == String {
    nonisolated mutating func removeTemporaryApps() {
        for key in keys where !isPersistentAppKey(key) { removeValue(forKey: key) }
    }
}
