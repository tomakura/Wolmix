import AudioToolbox
import Foundation
import Synchronization
import Testing
@testable import Wolmix

/// Real output-only HAL smoke test. Never touch the system default, input or volume.
struct HardwareOutputTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WOLMIX_HAL_CHECK"] == "1"))
    func builtInSilentOutput() async throws {
        let devices = try AudioObjectID.readDeviceList()
        let id = try #require(devices.first {
            $0.readTransportType() == .builtIn && $0.hasOutputStreams() && !$0.hasInputStreams()
        })
        let rate = try id.readNominalSampleRate()
        let counter = FrameCounter()
        let bus = try OutputBus(deviceID: id, sampleRate: rate) { data, frames in
            data.update(repeating: 0, count: frames * 2)
            counter.frames.wrappingAdd(frames, ordering: .relaxed)
        }
        defer { bus.stop() }
        try await Task.sleep(for: .seconds(2))
        let count = counter.frames.load(ordering: .relaxed)
        print("HAL output: \(rate) Hz, \(count) silent frames")
        #expect(count > Int(rate))
    }

    private final class FrameCounter: Sendable {
        let frames = Atomic<Int>(0)
    }
}
