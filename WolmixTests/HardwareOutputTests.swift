import AudioToolbox
import Foundation
import Synchronization
import Testing
@testable import Wolmix

/// Runs two tones through independent strips at the hardware clock. Mute the
/// final buffer before it reaches the speakers. Never open an input device.
struct HardwareOutputTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WOLMIX_HAL_CHECK"] == "1"))
    @MainActor func builtInSilentOutput() async throws {
        let devices = try AudioObjectID.readDeviceList()
        let id = try #require(devices.first {
            $0.readTransportType() == .builtIn && $0.hasOutputStreams() && !$0.hasInputStreams()
        })
        let rate = try id.readNominalSampleRate()
        let seconds = Int(ProcessInfo.processInfo.environment["WOLMIX_HAL_SECONDS"] ?? "2") ?? 2
        let probe = Probe(rate: rate)
        let bus = try OutputBus(deviceID: id, sampleRate: rate) { data, frames in
            probe.render(data, frames)
        }
        defer { bus.stop() }
        try await Task.sleep(for: .seconds(seconds))
        bus.stop()
        // Measure the feeds independently before summing and the final hardware mute.
        let a = probe.a.takePeaks()
        let b = probe.b.takePeaks()
        #expect(abs(a.x - 0.175) < 0.002 && a.x == a.y)
        #expect(abs(b.x - 0.100) < 0.002 && b.x == b.y)
        let count = probe.frames
        let stats = "HAL \(rate) Hz · \(seconds)s · \(count) frames · \(probe.blocks) blocks · \(probe.maxFrames) max frames · \(probe.overruns) DSP overruns · \(probe.invalid) invalid blocks · \(probe.elapsed) ns DSP · peaks \(a.x), \(b.x)"
        print(stats)
        Attachment.record(Data(stats.utf8), named: "HAL.txt")
        #expect(count > Int(rate * (Double(seconds) - 1)))
        #expect(probe.first.missingFrames + probe.second.missingFrames == 0)
        #expect(probe.first.droppedFrames + probe.second.droppedFrames == 0)
        #expect(probe.invalid == 0)
        #expect(probe.overruns == 0)
    }

    private nonisolated final class Probe: @unchecked Sendable {
        let rate: Double
        let a: MixStrip
        let b: MixStrip
        let master: MixStrip
        let first = BusFeed(asynchronous: true)
        let second = BusFeed(asynchronous: true)
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
        var frames = 0, blocks = 0, invalid = 0, maxFrames = 0, overruns = 0
        var elapsed: UInt64 = 0

        @MainActor init(rate: Double) {
            self.rate = rate
            a = MixStrip(rate: rate, master: false)
            b = MixStrip(rate: rate, master: false)
            master = MixStrip(rate: rate, master: true)
            a.update(gain: 0.7, bypassed: false, profile: nil, plugins: [])
            b.update(gain: 0.4, bypassed: false, profile: nil, plugins: [])
            master.update(gain: 1, bypassed: false, profile: nil, plugins: [])
            first.process = { [a] in a.render($0, frames: $1) }
            second.process = { [b] in b.render($0, frames: $1) }
        }
        deinit { scratch.deallocate() }

        func render(_ data: UnsafeMutablePointer<Float>, _ n: Int) {
            defer { data.update(repeating: 0, count: n * 2) }
            let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            for i in 0..<n {
                let phase = 2 * Double.pi * Double(frames + i) / rate
                data[i] = Float(sin(440 * phase)) * 0.25
                scratch[i] = Float(sin(1000 * phase)) * 0.25
            }
            first.write(data, frames: n, channels: 1, sampleRate: rate)
            second.write(scratch, frames: n, channels: 1, sampleRate: rate)
            first.render(data, frames: n, sampleRate: rate)
            second.render(scratch, frames: n, sampleRate: rate)
            for i in 0..<(n*2) { data[i] += scratch[i] }
            master.render(data, frames: n)
            if blocks > 1 && (!master.level.isFinite || master.level == 0) { invalid += 1 }
            frames += n
            blocks += 1
            maxFrames = max(maxFrames, n)
            let duration = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start
            if Double(duration) * rate > Double(n) * 1e9 { overruns += 1 }
            elapsed += duration
        }
    }
}
