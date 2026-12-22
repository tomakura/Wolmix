import AudioToolbox
import Synchronization
import Foundation

/// A single output callback owns the delay line and gain ramp.
final class MixStrip: @unchecked Sendable {
    private let target = Atomic<Float>(0)
    private let peak = Atomic<Float>(0)
    // Positive finite Float bit patterns sort in amplitude order. Keep transients
    // between UI frames without locking or calling the UI from the HAL callback.
    private let leftPeak = Atomic<UInt32>(0)
    private let rightPeak = Atomic<UInt32>(0)

    func takePeaks() -> SIMD2<Float> {
        SIMD2(Float(bitPattern: leftPeak.exchange(0, ordering: .relaxed)),
              Float(bitPattern: rightPeak.exchange(0, ordering: .relaxed)))
    }
    private let bypass = Atomic<Bool>(false)
    private let delay = Atomic<Int>(0)
    // Allocated on-demand from the control thread only when FX latency compensation (>0 frames) is requested.
    private let delayLine = Atomic<UnsafeMutableRawPointer?>(nil)
    private var delayStorage: UnsafeMutablePointer<SIMD2<Float>>?
    private var cursor = 0
    private var current: Float = 0
    private let step: Float
    let rate: Double
    let master: Bool
    private let equalizer: LoudnessEqualizer
    private let compensation: LoudnessCompensator
    private let normalize = Atomic(false)
    private let graphicEnabled = Atomic(false)
    let graphic: EQProcessor
    let correction: AutoEQProcessor
    let manual: ManualEQProcessor
    let effects = PluginChain()
    private var slots: [PluginSlot] = []
    private var curve: AutoEQProfile?
    private var protection: ManualEQProcessor.Protection = .off
    private var preamp = true
    private let preparation = DispatchQueue(label: "Wolmix.effects", qos: .userInitiated)

    init(rate: Double, master: Bool) {
        self.rate = rate
        self.master = master
        step = 1 / Float(rate * 0.005)
        var settings = LoudnessEqualizerSettings()
        settings.enabled = true
        equalizer = LoudnessEqualizer(settings: settings, sampleRate: Float(rate))
        compensation = LoudnessCompensator(sampleRate: rate)
        graphic = EQProcessor(sampleRate: rate)
        correction = AutoEQProcessor(sampleRate: rate)
        manual = ManualEQProcessor(sampleRate: rate)
    }

    deinit { delayStorage?.deallocate() }
    var level: Float { peak.load(ordering: .relaxed) }
    var latency: Int { bypass.load(ordering: .relaxed) ? 0 : effects.latencyFrames }
    var hasAllocatedDelayBuffer: Bool { delayLine.load(ordering: .relaxed) != nil }

    func compensate(_ frames: Int) {
        let clamped = min(65535, max(0, frames))
        if clamped > 0 && delayStorage == nil {
            let ptr = UnsafeMutablePointer<SIMD2<Float>>.allocate(capacity: 65536)
            ptr.initialize(repeating: .zero, count: 65536)
            delayStorage = ptr
            delayLine.store(UnsafeMutableRawPointer(ptr), ordering: .releasing)
        }
        delay.store(clamped, ordering: .releasing)
    }

    func update(gain: Float, bypassed: Bool, eq: EQSettings = .flat, auto: AutoEQProfile? = nil,
                usePreamp: Bool = true, profile: AutoEQProfile?,
                protection: ManualEQProcessor.Protection = .off, plugins: [PluginSlot]) {
        if graphic.currentSettings != eq {
            graphic.updateSettings(eq)
            graphicEnabled.store(eq.isEnabled && eq.bandGains.contains { $0 != 0 }, ordering: .releasing)
        }
        if correction.currentProfile != auto { correction.updateProfile(auto) }
        if preamp != usePreamp { correction.setPreampEnabled(usePreamp); preamp = usePreamp }
        if curve != profile || self.protection != protection {
            manual.updateProfile(profile, protection: protection)
            curve = profile
            self.protection = protection
        }
        if slots != plugins {
            slots = plugins
            preparation.async { [effects, rate] in effects.configure(plugins, sampleRate: rate) }
        }
        bypass.store(bypassed, ordering: .releasing)
        target.store(gain.isFinite ? max(0, gain) : 0, ordering: .releasing)
    }

    func loudness(normalize: Bool, listeningLevel: Float?) {
        self.normalize.store(normalize, ordering: .releasing)
        if let listeningLevel { compensation.updateForVolume(listeningLevel) }
        else { compensation.setEnabled(false) }
    }

    func render(_ ptr: UnsafeMutablePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        if !bypass.load(ordering: .acquiring) {
            if master { correction.process(input: ptr, output: ptr, frameCount: frames) }
            else {
                if normalize.load(ordering: .acquiring) {
                    equalizer.process(input: ptr, output: ptr, frameCount: frames, channelCount: 2)
                }
                if graphicEnabled.load(ordering: .acquiring) {
                    graphic.process(input: ptr, output: ptr, frameCount: frames)
                }
                if compensation.isEnabled { compensation.process(input: ptr, output: ptr, frameCount: frames) }
            }
            manual.process(input: ptr, output: ptr, frameCount: frames)
            effects.process(ptr, frames: frames)
        }
        let requested = target.load(ordering: .acquiring)
        let offset = delay.load(ordering: .acquiring)
        let rawHistory = delayLine.load(ordering: .acquiring)
        var high = SIMD2<Float>.zero
        if let rawHistory {
            let history = rawHistory.assumingMemoryBound(to: SIMD2<Float>.self)
            for i in 0..<frames {
                let pair = SIMD2(ptr[2*i], ptr[2*i+1])
                history[cursor] = pair
                let samples = history[(cursor - offset) & 65535]
                cursor = (cursor + 1) & 65535
                current = requested == 0 ? 0 : current + min(step, max(-step, requested - current))
                for c in 0..<2 {
                    let sample = samples[c] * current
                    let value = sample.isFinite ? sample : 0
                    high[c] = max(high[c], abs(value))
                    ptr[2*i+c] = master ? SoftLimiter.apply(value) : value
                }
            }
        } else {
            for i in 0..<frames {
                let samples = SIMD2(ptr[2*i], ptr[2*i+1])
                current = requested == 0 ? 0 : current + min(step, max(-step, requested - current))
                for c in 0..<2 {
                    let sample = samples[c] * current
                    let value = sample.isFinite ? sample : 0
                    high[c] = max(high[c], abs(value))
                    ptr[2*i+c] = master ? SoftLimiter.apply(value) : value
                }
            }
        }
        peak.store(max(high.x, high.y), ordering: .relaxed)
        if high.x > 0 { leftPeak.max(high.x.bitPattern, ordering: .relaxed) }
        if high.y > 0 { rightPeak.max(high.y.bitPattern, ordering: .relaxed) }
    }
}

@MainActor
final class MixGraph {
    final class Edge {
        let feed = BusFeed(asynchronous: true)
        let strip: MixStrip
        init(rate: Double) {
            strip = MixStrip(rate: rate, master: false)
            feed.process = { [strip] in strip.render($0, frames: $1) }
        }
    }
    final class Destination {
        let deviceID: AudioDeviceID
        let strip: MixStrip
        let bus: OutputBus
        var edges: [ObjectIdentifier: Edge] = [:]
        init(_ id: AudioDeviceID, rate: Double) throws {
            deviceID = id
            strip = MixStrip(rate: rate, master: true)
            bus = try OutputBus(deviceID: id, sampleRate: rate) { [strip] in strip.render($0, frames: $1) }
        }
    }
    private(set) var destinations: [String: Destination] = [:]
    func stop() {
        for destination in destinations.values { destination.bus.stop() }
        destinations.removeAll()
    }

    func synchronize(engine: AudioEngine, taps: [ProcessTapController]) -> String? {
        var feeds: [ObjectIdentifier: [BusFeed]] = [:]
        var errors: [String] = []
        let store = engine.settingsManager
        let monitor = engine.deviceVolumeMonitor
        let routes = Dictionary(grouping: taps.flatMap { tap in
            tap.currentDeviceUIDs.filter { !engine.shouldSilence(tap.app, on: [$0]) }.map { ($0, tap) }
        }, by: { $0.0 })
        for key in Array(destinations.keys) where routes[key] == nil || engine.deviceMonitor.device(for: key) == nil {
            destinations.removeValue(forKey: key)?.bus.stop()
        }
        for (uid, members) in routes {
            guard let device = engine.deviceMonitor.device(for: uid) else { continue }
            do {
                let rate = try device.id.readNominalSampleRate()
                guard rate.isFinite, rate >= 8000 else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioHardwareUnsupportedOperationError)) }
                if destinations[uid]?.deviceID != device.id || destinations[uid]?.strip.rate != rate {
                    destinations.removeValue(forKey: uid)?.bus.stop()
                    destinations[uid] = try Destination(device.id, rate: rate)
                }
                guard let dest = destinations[uid] else { continue }
                store.ensureMixExists(for: uid)
                let mix = store.snapshot(for: uid)
                let bypass = mix.bypass == true
                let deviceGain = monitor.outputProcessingGain(for: device.id)
                let muted = mix.outputMuted == true || monitor.muteStates[device.id] == true
                let protection = ManualEQProcessor.Protection(
                    autoHeadroom: mix.isEQAutoHeadroomEnabled
                )
                dest.strip.update(gain: muted ? 0 : deviceGain * pow(10, (mix.outputGainDB ?? 0)/20),
                                  bypassed: bypass, auto: engine.autoEQProfileForActivation(deviceUID: uid),
                                  usePreamp: store.autoEQPreampEnabled, profile: mix.manualEnabled ? mix.manual : nil,
                                  protection: protection,
                                  plugins: mix.outputEffects ?? [])
                var edges: [ObjectIdentifier: Edge] = [:]
                for (_, tap) in members {
                    let key = tap.app.persistenceIdentifier
                    let id = ObjectIdentifier(tap)
                    let edge = dest.edges[id] ?? Edge(rate: rate)
                    let gain = (mix.volumes[key] ?? store.appSettings.defaultNewAppVolume) * (mix.boosts[key] ?? 1)
                    edge.strip.update(gain: mix.mutes[key] == true ? 0 : gain, bypassed: bypass,
                                      eq: mix.curves[key] ?? .flat,
                                      profile: mix.disabledManualApps?.contains(key) == true ? nil : mix.appManual?[key],
                                      protection: protection,
                                      plugins: mix.appEffects?[key] ?? [])
                    let level = (monitor.volumes[device.id] ?? 1) * (mix.volumes[key] ?? 1)
                    edge.strip.loudness(normalize: store.appSettings.loudnessEqualizationEnabled,
                                        listeningLevel: store.appSettings.loudnessCompensationEnabled ? level : nil)
                    edges[id] = edge
                    feeds[id, default: []].append(edge.feed)
                }
                let longest = edges.values.map { $0.strip.latency }.max() ?? 0
                for edge in edges.values { edge.strip.compensate(longest - edge.strip.latency) }
                if dest.edges.keys != edges.keys {
                    dest.bus.setFeeds(edges.values.map(\.feed))
                    dest.edges = edges
                }
            } catch {
                destinations.removeValue(forKey: uid)?.bus.stop()
                errors.append("\(device.name): \(error.localizedDescription)")
            }
        }
        for tap in taps { tap.setBusFeeds(feeds[ObjectIdentifier(tap)] ?? []) }
        return errors.isEmpty ? nil : errors.joined(separator: "\n")
    }
}
