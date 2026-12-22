import Foundation
import Darwin
import os
import Synchronization

enum PluginCategory: String, CaseIterable, Identifiable, Sendable {
    case eq
    case dynamics
    case reverbDelay
    case modulation
    case distortion
    case spatialAnalysis
    case other

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .eq: return String(localized: "EQ・フィルター")
        case .dynamics: return String(localized: "ダイナミクス")
        case .reverbDelay: return String(localized: "リバーブ・ディレイ")
        case .modulation: return String(localized: "モジュレーション・ピッチ")
        case .distortion: return String(localized: "歪み・アンプ")
        case .spatialAnalysis: return String(localized: "空間・解析")
        case .other: return String(localized: "その他")
        }
    }

    static func classify(rawCategory: String?, name: String) -> PluginCategory {
        let cat = (rawCategory ?? "").lowercased()
        let lowerName = name.lowercased()

        // 1. Check JUCE / VST3 explicit category tokens first
        if cat.contains("eq") || cat.contains("filter") { return .eq }
        if cat.contains("dynamics") || cat.contains("compressor") || cat.contains("limiter") || cat.contains("gate") { return .dynamics }
        if cat.contains("reverb") || cat.contains("delay") { return .reverbDelay }
        if cat.contains("modulation") || cat.contains("pitch") || cat.contains("chorus") || cat.contains("flanger") || cat.contains("phaser") { return .modulation }
        if cat.contains("distortion") || cat.contains("overdrive") || cat.contains("amp") { return .distortion }
        if cat.contains("spatial") || cat.contains("analyzer") || cat.contains("meter") || cat.contains("surround") || cat.contains("pan") { return .spatialAnalysis }

        // 2. Fallback keyword classification from plugin name (handles generic AU "Effect")
        let eqWords = ["eq", "equalizer", "filter", "lowpass", "highpass", "bandpass", "shelf", "curves", "soothe", "pro-q", "tone"]
        if eqWords.contains(where: { lowerName.contains($0) }) { return .eq }

        let dynWords = ["comp", "limit", "gate", "expand", "de-ess", "deess", "ott", "1176", "la-2a", "la2a", "maxim", "loudness", "level", "transient", "punch", "multiband", "dynamics", "peak", "clipper", "pro-l", "pro-c", "pro-mb"]
        if dynWords.contains(where: { lowerName.contains($0) }) { return .dynamics }

        let revWords = ["reverb", "verb", "delay", "echo", "room", "hall", "plate", "spring", "shimmer", "valhalla", "raum"]
        if revWords.contains(where: { lowerName.contains($0) }) { return .reverbDelay }

        let modWords = ["chorus", "flang", "phas", "tremolo", "vibrato", "rotary", "pitch", "harmon", "detune", "octave", "auto-tune", "autotune", "vocal", "widener", "microshift"]
        if modWords.contains(where: { lowerName.contains($0) }) { return .modulation }

        let distWords = ["distort", "saturat", "overdrive", "fuzz", "amp", "guitar", "tube", "tape", "console", "preamp", "drive", "crush", "bit", "decimat", "610", "bias"]
        if distWords.contains(where: { lowerName.contains($0) }) { return .distortion }

        let spatialWords = ["insight", "meter", "analyz", "analys", "span", "scope", "spectrum", "stereo", "imager", "spatial", "binaural", "panner", "pan ", "surround", "matrix", "mid-side", "m/s"]
        if spatialWords.contains(where: { lowerName.contains($0) }) { return .spatialAnalysis }

        return .other
    }
}

struct PluginDescriptor: Codable, Identifiable, Sendable {
    let format: String
    let identifier: String
    let name: String
    let xml: String
    let category: String?
    let manufacturer: String?

    init(
        format: String,
        identifier: String,
        name: String,
        xml: String,
        category: String? = nil,
        manufacturer: String? = nil
    ) {
        self.format = format
        self.identifier = identifier
        self.name = name
        self.xml = xml
        self.category = category
        self.manufacturer = manufacturer
    }

    var id: String { identifier }
    var uniqueKey: String { "\(format)::\(identifier)" }
    var slot: PluginSlot { PluginSlot(format: format, identifier: identifier, name: name) }

    /// Extracts an XML attribute value (e.g. `category="..."` or `manufacturer="..."`) from JUCE plugin XML.
    func xmlAttribute(_ attribute: String) -> String? {
        let needle = "\(attribute)=\""
        guard let startRange = xml.range(of: needle) else { return nil }
        guard let endIndex = xml[startRange.upperBound...].firstIndex(of: "\"") else { return nil }
        let value = String(xml[startRange.upperBound..<endIndex])
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var resolvedManufacturer: String? {
        if let manufacturer, !manufacturer.isEmpty { return manufacturer }
        return xmlAttribute("manufacturer")
    }

    var resolvedRawCategory: String? {
        if let category, !category.isEmpty { return category }
        return xmlAttribute("category")
    }

    var resolvedCategory: PluginCategory {
        PluginCategory.classify(rawCategory: resolvedRawCategory, name: name)
    }

    static let catalogChanged = Notification.Name("WolmixPluginCatalogChanged")
    static let cacheKey = "pluginCatalog.v1"
    static var catalog: [Self] {
        guard let data = UserDefaults.standard.data(forKey: cacheKey) else { return [] }
        do { return try JSONDecoder().decode([Self].self, from: data) }
        catch {
            Logger().error("Plugin catalog: \(error.localizedDescription)")
            return []
        }
    }
}

/// Groups multiple format variants (e.g., VST3 + AU) of the same plugin into a single list item.
struct PluginGroup: Identifiable, Sendable {
    let id: String
    let name: String
    let manufacturer: String?
    let category: PluginCategory
    /// Sorted with VST3 preferred over AU.
    let variants: [PluginDescriptor]

    var preferred: PluginDescriptor { variants[0] }

    static func group(_ descriptors: [PluginDescriptor], formatFilter: String? = nil) -> [PluginGroup] {
        let filtered = formatFilter == nil
            ? descriptors
            : descriptors.filter { $0.format == formatFilter }

        var buckets: [String: [PluginDescriptor]] = [:]
        for item in filtered {
            let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            buckets[key, default: []].append(item)
        }

        return buckets.compactMap { key, items -> PluginGroup? in
            guard !items.isEmpty else { return nil }
            // Prefer VST3 over AU when both formats exist; deduplicate identical format+identifier
            var seen = Set<String>()
            let unique = items.filter { seen.insert($0.uniqueKey).inserted }
            let sorted = unique.sorted { a, b in
                if a.format != b.format { return a.format == "VST3" }
                return a.identifier < b.identifier
            }
            let primary = sorted[0]
            // Prefer a more specific category from VST3 metadata if AU only reported "Effect"
            let category = sorted.first(where: { $0.resolvedCategory != .other })?.resolvedCategory ?? primary.resolvedCategory
            let manufacturer = sorted.compactMap(\.resolvedManufacturer).first
            return PluginGroup(
                id: key,
                name: primary.name,
                manufacturer: manufacturer,
                category: category,
                variants: sorted
            )
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct PluginFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// A directory per invocation keeps plugin stdout and binary state separate.
final class PluginHost {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let process = Process()

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        process.executableURL = Bundle.main.executableURL?.deletingLastPathComponent()
            .appendingPathComponent("WolmixPluginHost")
        process.standardOutput = FileHandle.nullDevice
    }

    deinit {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        do { try FileManager.default.removeItem(at: directory) }
        catch { Logger().error("Plugin cleanup: \(error.localizedDescription)") }
    }

    func prepare(_ slot: PluginSlot, descriptor: PluginDescriptor, rate: Double) throws {
        try Data(descriptor.xml.utf8).write(to: directory.appendingPathComponent("plugin"))
        try Data(String(rate).utf8).write(to: directory.appendingPathComponent("rate"))
        try slot.state.write(to: directory.appendingPathComponent("state"))
    }

    func start(_ action: String, _ format: String) throws {
        process.arguments = [action, format, directory.path]
        try process.run()
    }

    func request(_ action: String, _ format: String, candidate: String = "") throws -> Data {
        try Data(candidate.utf8).write(to: directory.appendingPathComponent("candidate"))
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        try start(action, format)
        if done.wait(timeout: action == "edit" ? .distantFuture : .now() + 15) == .timedOut {
            throw PluginFailure(String(localized: "応答なし \(candidate)"))
        }
        guard process.terminationStatus == 0 else {
            throw PluginFailure(String(localized: "\(format) \(candidate) 終了コード \(process.terminationStatus)"))
        }
        return try Data(contentsOf: directory.appendingPathComponent("result"))
    }

    private static let scanning = Atomic<Bool>(false)
    static let quarantineKey = "pluginQuarantine.v1"

    static var quarantinedCandidates: [String] {
        (UserDefaults.standard.stringArray(forKey: quarantineKey) ?? []).sorted()
    }

    /// Converts a raw JUCE candidate path or AU component identifier into a human-readable label.
    static func friendlyCandidateName(_ raw: String) -> String {
        if raw.hasPrefix("/") {
            let url = URL(fileURLWithPath: raw)
            let ext = url.pathExtension.uppercased()
            let base = url.deletingPathExtension().lastPathComponent
            return ext.isEmpty ? base : "\(base) (\(ext))"
        }
        // AudioUnit:Effects/aufx,U3A1,UADx -> UADx · U3A1 (AU)
        if let slash = raw.lastIndex(of: "/") {
            let comps = raw[raw.index(after: slash)...].split(separator: ",").map(String.init)
            if comps.count == 3 {
                return "\(comps[2]) · \(comps[1]) (AU)"
            }
        }
        return raw
    }

    static func scan(retry: Bool) throws -> ([PluginDescriptor], [String]) {
        guard !scanning.exchange(true, ordering: .acquiringAndReleasing) else {
            throw PluginFailure(String(localized: "別の画面でスキャン中です。"))
        }
        defer { scanning.store(false, ordering: .releasing) }
        let defaults = UserDefaults.standard
        let key = quarantineKey
        if retry { defaults.removeObject(forKey: key) }
        var blocked = Set(defaults.stringArray(forKey: key) ?? [])
        var found = [PluginDescriptor]()
        var failures = [String]()
        let decoder = JSONDecoder()
        for format in ["AU", "VST3"] {
            let candidates = try decoder.decode([String].self, from: PluginHost().request("list", format))
            for candidate in candidates {
                if format == "AU", !candidate.contains("/aufx,"), !candidate.contains("/aumf,") { continue }
                if blocked.contains(candidate) {
                    failures.append(friendlyCandidateName(candidate))
                    continue
                }
                do {
                    let data = try PluginHost().request("scan", format, candidate: candidate)
                    found += try decoder.decode([PluginDescriptor].self, from: data)
                } catch {
                    blocked.insert(candidate)
                    defaults.set(Array(blocked), forKey: key)
                    failures.append(friendlyCandidateName(candidate))
                }
            }
        }
        found.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        defaults.set(try JSONEncoder().encode(found), forKey: PluginDescriptor.cacheKey)
        NotificationCenter.default.post(name: PluginDescriptor.catalogChanged, object: nil)
        return (found, failures)
    }
}
