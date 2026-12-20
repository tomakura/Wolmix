import AudioToolbox
import Foundation
import Synchronization

// One control writer. Readers never wait or release the last reference to a feed.
// Sequential consistency orders reader entry against pointer replacement and reclamation.
nonisolated final class BusFeeds: @unchecked Sendable {
    private final class Snapshot {
        let feeds: [BusFeed]
        init(_ feeds: [BusFeed]) { self.feeds = feeds }
    }
    private let current = Atomic<UnsafeRawPointer?>(nil)
    private let readers = Atomic<Int>(0)
    private var owned: Snapshot?
    private var retired: [Snapshot] = []

    // Control writer only. nil selects the original direct rendering path.
    @MainActor var snapshot: [BusFeed]? { owned?.feeds }

    func publish(_ feeds: [BusFeed]) {
        let next = Snapshot(feeds)
        if let owned { retired.append(owned) }
        owned = next
        current.store(UnsafeRawPointer(Unmanaged.passUnretained(next).toOpaque()), ordering: .sequentiallyConsistent)
        if readers.load(ordering: .sequentiallyConsistent) == 0 { retired.removeAll() }
    }

    @discardableResult
    func read(_ body: ([BusFeed]) -> Void) -> Bool {
        readers.wrappingAdd(1, ordering: .sequentiallyConsistent)
        defer { readers.wrappingSubtract(1, ordering: .sequentiallyConsistent) }
        guard let pointer = current.load(ordering: .sequentiallyConsistent) else { return false }
        body(Unmanaged<Snapshot>.fromOpaque(pointer).takeUnretainedValue().feeds)
        return true
    }
}

// Each edge belongs to exactly one tap and one output clock.
nonisolated final class BusFeed: @unchecked Sendable {
    var process: (@Sendable (UnsafeMutablePointer<Float>, Int) -> Void)?
    private static let capacity = 16384
    // Queued frames may outlive the tap that produced them during a rate change.
    private struct Frame {
        let pair: SIMD2<Float>
        let rate: Double
    }
    private let samples = UnsafeMutablePointer<Frame>.allocate(capacity: capacity)
    private let head = Atomic<Int>(0)
    private let tail = Atomic<Int>(0)
    private var phase = 0.0
    private let asynchronous: Bool
    private var primed = false
    private var filteredError = 0.0
    private let overflows = Atomic<Int>(0)
    private let underruns = Atomic<Int>(0)
    var droppedFrames: Int { overflows.load(ordering: .relaxed) }
    var missingFrames: Int { underruns.load(ordering: .relaxed) }

    init(asynchronous: Bool = false) {
        self.asynchronous = asynchronous
        samples.initialize(repeating: Frame(pair: .zero, rate: 0), count: Self.capacity)
    }
    deinit { samples.deallocate() }

    func write(_ input: UnsafePointer<Float>, frames: Int, channels: Int, sampleRate: Double) {
        let start = head.load(ordering: .relaxed)
        let free = Self.capacity - (start &- tail.load(ordering: .acquiring))
        let count = min(frames, free)
        if count < frames { overflows.wrappingAdd(frames - count, ordering: .relaxed) }
        for i in 0..<count {
            let index = i * channels
            samples[(start &+ i) & (Self.capacity - 1)] =
                Frame(pair: SIMD2(input[index], input[index + (channels > 1 ? 1 : 0)]), rate: sampleRate)
        }
        head.store(start &+ count, ordering: .releasing)
    }

    func render(_ output: UnsafeMutablePointer<Float>, frames: Int, sampleRate: Double) {
        let start = tail.load(ordering: .relaxed)
        let available = head.load(ordering: .acquiring) &- start
        // Independent HAL clocks drift even at the same nominal rate. Keep a
        // cushion of one callback and slowly correct the rate, up to 0.2%.
        var correction = 1.0
        if asynchronous {
            let ratio = available == 0 ? 1 : samples[start & (Self.capacity - 1)].rate / sampleRate
            let desired = min(Double(Self.capacity) * 0.75, max(64, 2 * Double(frames) * ratio))
            if !primed {
                guard Double(available) >= desired else {
                    output.update(repeating: 0, count: frames * 2)
                    return
                }
                primed = true
                filteredError = 0
            }
            let error = (Double(available) - desired) / desired
            filteredError += min(1, Double(frames) / (sampleRate * 0.5)) * (error - filteredError)
            correction += min(0.002, max(-0.002, filteredError * 0.004))
        }
        var count = 0
        while count < frames && phase < Double(available) {
            let offset = Int(phase)
            let fraction = Float(phase - Double(offset))
            if fraction != 0 && offset + 1 == available { break }
            let index = start &+ offset
            let frame = samples[index & (Self.capacity - 1)]
            var pair = frame.pair
            if fraction != 0 {
                let next = samples[(index &+ 1) & (Self.capacity - 1)]
                pair += (next.pair - pair) * fraction
            }
            output[count * 2] = pair.x
            output[count * 2 + 1] = pair.y
            count += 1
            phase += frame.rate / sampleRate * correction
        }
        let consumed = min(Int(phase), available)
        phase -= Double(consumed)
        tail.store(start &+ consumed, ordering: .releasing)
        (output + count * 2).update(repeating: 0, count: (frames - count) * 2)
        if count < frames {
            underruns.wrappingAdd(frames - count, ordering: .relaxed)
            primed = false
        }
        process?(output, frames)
    }
}

nonisolated final class BusMixer: @unchecked Sendable {
    let feeds = BusFeeds()
    private static let capacity = 4096
    private let mix = UnsafeMutablePointer<Float>.allocate(capacity: capacity * 2)
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: capacity * 2)
    private let sampleRate: Double
    private let stereo: (left: Int, right: Int)
    private let process: @Sendable (UnsafeMutablePointer<Float>, Int) -> Void

    init(sampleRate: Double, stereo: (Int, Int), process: @escaping @Sendable (UnsafeMutablePointer<Float>, Int) -> Void) {
        self.sampleRate = sampleRate
        self.stereo = stereo
        self.process = process
        mix.initialize(repeating: 0, count: Self.capacity * 2)
        scratch.initialize(repeating: 0, count: Self.capacity * 2)
    }

    deinit {
        mix.deallocate()
        scratch.deallocate()
    }

    func render(_ outputs: UnsafeMutableAudioBufferListPointer) {
        var frames = 0
        var channels = 0
        for buffer in outputs {
            channels += Int(buffer.mNumberChannels)
            guard let data = buffer.mData, buffer.mNumberChannels > 0 else { continue }
            memset(data, 0, Int(buffer.mDataByteSize))
            frames = max(frames, Int(buffer.mDataByteSize) / 4 / Int(buffer.mNumberChannels))
        }
        var base = 0
        while base < frames {
            let count = min(Self.capacity, frames - base)
            mix.update(repeating: 0, count: count * 2)
            feeds.read { sources in
                for source in sources {
                    source.render(scratch, frames: count, sampleRate: sampleRate)
                    for i in 0..<(count * 2) { mix[i] += scratch[i] }
                }
            }
            process(mix, count)
            var first = 0
            for buffer in outputs {
                let width = Int(buffer.mNumberChannels)
                defer { first += width }
                guard let data = buffer.mData, width > 0 else { continue }
                let out = data.assumingMemoryBound(to: Float.self)
                let end = min(base + count, Int(buffer.mDataByteSize) / 4 / width)
                guard base < end else { continue }
                for frame in base..<end {
                    let i = (frame - base) * 2
                    if channels == 1 {
                        out[frame] = (mix[i] + mix[i + 1]) * 0.5
                    } else {
                        if (first..<(first + width)).contains(stereo.left) {
                            out[frame * width + stereo.left - first] = mix[i]
                        }
                        if (first..<(first + width)).contains(stereo.right) {
                            out[frame * width + stereo.right - first] = mix[i + 1]
                        }
                    }
                }
            }
            base += count
        }
    }
}

nonisolated final class OutputBus: @unchecked Sendable {
    private let deviceID: AudioDeviceID
    private let mixer: BusMixer
    private var proc: AudioDeviceIOProcID?

    init(deviceID: AudioDeviceID, sampleRate: Double, process: @escaping @Sendable (UnsafeMutablePointer<Float>, Int) -> Void) throws {
        guard sampleRate.isFinite, sampleRate > 0 else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioDeviceUnsupportedFormatError))
        }
        try deviceID.validateMixOutput()
        self.deviceID = deviceID
        mixer = BusMixer(sampleRate: sampleRate, stereo: deviceID.preferredStereoChannelIndices(), process: process)
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, deviceID, nil) { @Sendable [mixer] _, _, _, output, _ in
            mixer.render(UnsafeMutableAudioBufferListPointer(output))
        }
        guard status == noErr, let proc else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        do { try deviceID.disableAllInputs(for: proc) }
        catch {
            AudioDeviceDestroyIOProcID(deviceID, proc)
            self.proc = nil
            throw error
        }
        let start = AudioDeviceStart(deviceID, proc)
        guard start == noErr else {
            AudioDeviceDestroyIOProcID(deviceID, proc)
            self.proc = nil
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(start))
        }
    }

    func setFeeds(_ feeds: [BusFeed]) { mixer.feeds.publish(feeds) }

    func stop() {
        guard let proc else { return }
        AudioDeviceStop(deviceID, proc)
        AudioDeviceDestroyIOProcID(deviceID, proc)
        self.proc = nil
    }

    deinit { stop() }
}
