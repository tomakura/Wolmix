import Foundation
import Darwin
import os
import Synchronization

struct PluginDescriptor: Codable, Identifiable, Sendable {
    let format: String
    let identifier: String
    let name: String
    let xml: String
    var id: String { identifier }
    var slot: PluginSlot { PluginSlot(format: format, identifier: identifier, name: name) }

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
                    failures.append(String(localized: "隔離中 \(candidate)"))
                    continue
                }
                do {
                    let data = try PluginHost().request("scan", format, candidate: candidate)
                    found += try decoder.decode([PluginDescriptor].self, from: data)
                } catch {
                    blocked.insert(candidate)
                    defaults.set(Array(blocked), forKey: key)
                    failures.append(error.localizedDescription)
                }
            }
        }
        found.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        defaults.set(try JSONEncoder().encode(found), forKey: PluginDescriptor.cacheKey)
        NotificationCenter.default.post(name: PluginDescriptor.catalogChanged, object: nil)
        return (found, failures)
    }
}
