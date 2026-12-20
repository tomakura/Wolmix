// Wolmix/Audio/Extensions/AudioDeviceID+Streams.swift
import AudioToolbox
import Foundation

// MARK: - Stream Queries

nonisolated extension AudioDeviceID {
    private static let outputStreamDirection: UInt32 = 0

    func hasOutputStreams() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let err = AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size)
        guard err == noErr else { return false }
        return size > 0
    }

    func hasInputStreams() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let err = AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size)
        guard err == noErr else { return false }
        return size > 0
    }

    /// Reads stream object IDs for a given scope.
    private func readStreams(scope: AudioObjectPropertyScope) throws -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )

        var size: UInt32 = 0
        var err = AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size)
        guard err == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(err))
        }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var streams = [AudioObjectID](repeating: .unknown, count: count)
        err = AudioObjectGetPropertyData(self, &address, 0, nil, &size, &streams)
        guard err == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(err))
        }
        return streams
    }

    /// Number of streams in the given scope (input/output). Counts streams, not channels.
    func streamCount(scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size) == noErr else { return 0 }
        return Int(size) / MemoryLayout<AudioObjectID>.size
    }

    /// Returns the first output stream index in the device's global stream list.
    /// CATapDescription(deviceUID:stream:) expects this global index, not an output-only index.
    func firstOutputStreamIndex() throws -> UInt {
        let globalStreams = try readStreams(scope: kAudioObjectPropertyScopeGlobal)
        for (index, streamID) in globalStreams.enumerated() {
            let direction: UInt32 = try streamID.read(kAudioStreamPropertyDirection, defaultValue: 0)
            if direction == Self.outputStreamDirection {
                return UInt(index)
            }
        }

        // Fallback for devices that do not expose direction on global stream list.
        let outputStreams = try readStreams(scope: kAudioObjectPropertyScopeOutput)
        if !outputStreams.isEmpty {
            return 0
        }

        throw NSError(domain: "AudioDeviceID+Streams", code: -1, userInfo: [NSLocalizedDescriptionKey: "No output stream found"])
    }

    /// Returns preferred stereo channels as zero-based indices.
    /// CoreAudio reports channels as 1-based element numbers.
    func preferredStereoChannelIndices() -> (left: Int, right: Int) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyPreferredChannelsForStereo,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        var channels: [UInt32] = [1, 2]
        var size = UInt32(MemoryLayout<UInt32>.size * channels.count)
        let err = AudioObjectGetPropertyData(self, &address, 0, nil, &size, &channels)
        guard err == noErr, channels.count >= 2 else { return (0, 1) }

        let left = Swift.max(0, Int(channels[0]) - 1)
        let right = Swift.max(0, Int(channels[1]) - 1)
        return (left, right)
    }

    /// Returns the total number of output channels reported by the device's
    /// stream configuration (sum of all output buffers).
    func outputChannelCount() -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        var size: UInt32 = 0
        let sizeErr = AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size)
        guard sizeErr == noErr, size >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return 0
        }

        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }

        let list = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        var mutableSize = size
        let dataErr = AudioObjectGetPropertyData(self, &address, 0, nil, &mutableSize, list)
        guard dataErr == noErr else { return 0 }

        let bufferList = UnsafeMutableAudioBufferListPointer(list)
        return bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}

nonisolated extension AudioDeviceID {
    /// A dedicated render bus must not activate duplex hardware inputs.
    func disableAllInputs(for procID: AudioDeviceIOProcID) throws {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let result = AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size)
        guard result == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
        let count = Int(size) / MemoryLayout<AudioStreamID>.size
        guard count > 0 else { return }
        let err = setInputUsage(Array(repeating: 0, count: count), for: procID)
        guard err == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(err)) }
    }

    func setInputUsage(_ flagsArray: [UInt32], for procID: AudioDeviceIOProcID) -> OSStatus {
        let inputCount = flagsArray.count
        // AudioHardwareIOProcStreamUsage is a variable-length C struct:
        //   { void* mIOProc; UInt32 mNumberStreams; UInt32 mStreamIsOn[mNumberStreams]; }
        let headerSize = MemoryLayout<UnsafeMutableRawPointer>.size + MemoryLayout<UInt32>.size
        let totalSize = headerSize + inputCount * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: totalSize,
            alignment: MemoryLayout<UnsafeMutableRawPointer>.alignment
        )
        defer { raw.deallocate() }

        raw.storeBytes(of: unsafeBitCast(procID, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(inputCount), toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
        let flags = raw.advanced(by: headerSize)
        for (i, isUsed) in flagsArray.enumerated() {
            flags.advanced(by: i * MemoryLayout<UInt32>.size).storeBytes(of: isUsed, as: UInt32.self)
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIOProcStreamUsage,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        return AudioObjectSetPropertyData(self, &address, 0, nil, UInt32(totalSize), raw)
    }

    func validateMixOutput() throws {
        let streams = try readStreams(scope: kAudioObjectPropertyScopeOutput)
        guard !streams.isEmpty else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioDeviceUnsupportedFormatError))
        }
        for stream in streams {
            let format: AudioStreamBasicDescription = try stream.read(kAudioStreamPropertyVirtualFormat,
                defaultValue: AudioStreamBasicDescription())
            guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  format.mBitsPerChannel == 32, format.mChannelsPerFrame > 0 else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioDeviceUnsupportedFormatError))
            }
        }
    }
}
