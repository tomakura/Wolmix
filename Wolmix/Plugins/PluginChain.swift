import Darwin
import Foundation
import os
import Synchronization

// Mirrors AudioRing in the helper. The producer never waits for the consumer.
// A lookahead lets variable-sized callbacks read a continuous delayed stream.
final class PluginStage: @unchecked Sendable {
    private static let capacity = 16384
    private static let headerBytes = 32
    private static let bytes = headerBytes + capacity * 8
    private let delay = Atomic<Int>(1024)
    let slot: PluginSlot
    let rate: Double
    let descriptor: PluginDescriptor
    private let host: PluginHost
    private let wakePipe = Pipe()
    private let wakeWriteFD: Int32
    private let mapping: UnsafeMutableRawPointer
    private let header: UnsafeMutablePointer<Atomic<UInt32>>
    private let samples: UnsafeMutablePointer<Float>
    private var written: UInt32 = 0
    private var priming = 1024
    private let editing = Atomic<Bool>(false)
    private let failed = Atomic<Bool>(false)
    private let underruns = Atomic<Int>(0)

    init(_ slot: PluginSlot, _ descriptor: PluginDescriptor, _ rate: Double) throws {
        self.slot = slot
        self.rate = rate
        self.descriptor = descriptor
        host = try PluginHost()
        try host.prepare(slot, descriptor: descriptor, rate: rate)
        let file = host.directory.appendingPathComponent("ring")
        try Data(count: Self.bytes).write(to: file)
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        let ptr = mmap(nil, Self.bytes, PROT_READ | PROT_WRITE, MAP_SHARED, handle.fileDescriptor, 0)
        guard let ptr, ptr != MAP_FAILED else { throw PluginFailure(String(localized: "共有メモリを作成できません")) }
        mapping = ptr
        header = ptr.bindMemory(to: Atomic<UInt32>.self, capacity: 8)
        samples = (ptr + Self.headerBytes).bindMemory(to: Float.self, capacity: Self.capacity * 2)
        wakeWriteFD = wakePipe.fileHandleForWriting.fileDescriptor
        let flags = fcntl(wakeWriteFD, F_GETFL, 0)
        if flags >= 0 { _ = fcntl(wakeWriteFD, F_SETFL, flags | O_NONBLOCK) }
        host.process.standardInput = wakePipe.fileHandleForReading
        host.process.terminationHandler = { [weak self] _ in
            self?.failed.store(true, ordering: .releasing)
        }
        try host.start("run", slot.format)
        try? wakePipe.fileHandleForReading.close()
    }

    deinit {
        try? wakePipe.fileHandleForWriting.close()
        munmap(mapping, Self.bytes)
    }

    #if PLUGIN_HOST_TESTS
    func simulateCrash() { kill(host.process.processIdentifier, SIGKILL) }
    #endif

    var latency: Int {
        guard !failed.load(ordering: .relaxed), header[2].load(ordering: .acquiring) != 0 else { return 0 }
        return Int(header[3].load(ordering: .relaxed)) + delay.load(ordering: .relaxed)
    }

    func edit() throws -> Data {
        guard !editing.exchange(true, ordering: .acquiringAndReleasing) else {
            throw PluginFailure(String(localized: "設定画面はすでに開いています。"))
        }
        defer { editing.store(false, ordering: .releasing) }
        let result = host.directory.appendingPathComponent("result")
        if FileManager.default.fileExists(atPath: result.path) { try FileManager.default.removeItem(at: result) }
        let request = host.directory.appendingPathComponent("open")
        try Data().write(to: request)
        let deadline = ContinuousClock.now + .seconds(15)
        while host.process.isRunning {
            if FileManager.default.fileExists(atPath: result.path) { return try Data(contentsOf: result) }
            if ContinuousClock.now > deadline && FileManager.default.fileExists(atPath: request.path) {
                throw PluginFailure(String(localized: "設定画面が応答しません。"))
            }
            usleep(100_000)
        }
        throw PluginFailure(String(localized: "設定の保存前にプラグインが停止しました。"))
    }

    var status: String {
        guard host.process.isRunning, !failed.load(ordering: .relaxed) else { return String(localized: "停止・バイパス") }
        guard latency > 0 else { return String(localized: "読み込み中") }
        let missed = underruns.load(ordering: .relaxed)
        let transfer = delay.load(ordering: .relaxed)
        return String(localized: "報告 \(latency - transfer) + 転送 \(transfer) samples") + (missed > 0 ? String(localized: "・遅延超過 \(missed) 回") : "")
    }

    func render(_ buffer: UnsafeMutablePointer<Float>, _ frames: Int) {
        guard latency > 0 else { return }
        let processed = header[1].load(ordering: .acquiring)
        let pending = Int(written &- processed)
        guard frames <= Self.capacity / 2, pending + frames <= Self.capacity else {
            failed.store(true, ordering: .relaxed)
            return
        }
        let previous = delay.load(ordering: .relaxed)
        let transfer = max(previous, frames)
        if transfer != previous {
            priming += transfer - previous
            delay.store(transfer, ordering: .relaxed)
        }
        let head = Int(written) % Self.capacity
        let first = min(frames, Self.capacity - head)
        (samples + head * 2).update(from: buffer, count: first * 2)
        if frames > first { samples.update(from: buffer + first * 2, count: (frames - first) * 2) }
        header[0].store(written &+ UInt32(frames), ordering: .sequentiallyConsistent)
        if header[4].load(ordering: .sequentiallyConsistent) != 0 {
            var wakeByte: UInt8 = 1
            _ = Darwin.write(wakeWriteFD, &wakeByte, 1)
        }

        let skip = min(priming, frames)
        priming -= skip
        if skip > 0 { buffer.update(repeating: 0, count: skip * 2) }
        if pending + frames <= transfer {
            let tail = (head + Self.capacity - transfer + skip) % Self.capacity
            let count = min(frames - skip, Self.capacity - tail)
            (buffer + skip * 2).update(from: samples + tail * 2, count: count * 2)
            if frames > skip + count {
                (buffer + (skip + count) * 2).update(from: samples, count: (frames - skip - count) * 2)
            }
        } else {
            underruns.wrappingAdd(1, ordering: .relaxed)
        }
        written &+= UInt32(frames)
    }
}

final class PluginChain: Sendable {
    private struct Configuration {
        var slots: [PluginSlot] = []
        var rate = 0.0
        var observer: NSObjectProtocol?
    }

    private let configuration = OSAllocatedUnfairLock(uncheckedState: Configuration())
    private let stages = OSAllocatedUnfairLock(initialState: [PluginStage]())
    private static let active = OSAllocatedUnfairLock(uncheckedState: NSMapTable<NSUUID, PluginStage>.strongToWeakObjects())

    static func edit(_ slot: PluginSlot, descriptor: PluginDescriptor) throws -> Data {
        let current = active.withLockUnchecked { $0.object(forKey: slot.id as NSUUID) }
        if let current, current.slot == slot, current.latency > 0 {
            return try current.edit()
        }
        let host = try PluginHost()
        try host.prepare(slot, descriptor: descriptor, rate: current?.rate ?? 48000)
        return try host.request("edit", slot.format)
    }

    static func status(_ id: UUID) -> String? {
        active.withLockUnchecked { $0.object(forKey: id as NSUUID)?.status }
    }

    deinit {
        configuration.withLockUnchecked {
            if let observer = $0.observer { NotificationCenter.default.removeObserver(observer) }
        }
    }

    func configure(_ slots: [PluginSlot], sampleRate: Double) {
        configuration.withLockUnchecked { config in
            if config.observer == nil {
                config.observer = NotificationCenter.default.addObserver(
                    forName: PluginDescriptor.catalogChanged, object: nil, queue: nil
                ) { [weak self] _ in self?.reload() }
            }
            config.slots = slots
            config.rate = sampleRate
            prepare(slots, sampleRate: sampleRate)
        }
    }

    private func reload() {
        configuration.withLockUnchecked { prepare($0.slots, sampleRate: $0.rate) }
    }

    private func prepare(_ slots: [PluginSlot], sampleRate: Double) {
        let old = stages.withLock { $0 }
        let catalog = slots.isEmpty ? [] : PluginDescriptor.catalog
        var next = [PluginStage]()
        for slot in slots where !slot.bypassed {
            guard let descriptor = catalog.first(where: { $0.identifier == slot.identifier && $0.format == slot.format }) else { continue }
            do {
                let stage: PluginStage
                if let existing = old.first(where: { $0.slot == slot && $0.rate == sampleRate && $0.descriptor.xml == descriptor.xml }) {
                    stage = existing
                } else {
                    stage = try PluginStage(slot, descriptor, sampleRate)
                }
                next.append(stage)
                Self.active.withLockUnchecked { $0.setObject(stage, forKey: slot.id as NSUUID) }
            } catch { Logger().error("Plugin \(slot.name): \(error.localizedDescription)") }
        }
        stages.withLock { [next] in $0 = next }
    }

    var latencyFrames: Int { stages.withLock { $0.reduce(0) { $0 + $1.latency } } }

    func process(_ buffer: UnsafeMutablePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        _ = stages.withLockIfAvailableUnchecked { chain in
            for stage in chain { stage.render(buffer, frames) }
        }
    }
}
