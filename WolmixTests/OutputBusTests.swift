import AudioToolbox
import Testing
@testable import Wolmix

struct OutputBusTests {
    @Test func emptyPublicationEnablesSilentRouting() {
        let routes = BusFeeds()
        #expect(!routes.read { _ in Issue.record("Unexpected routing") })
        routes.publish([])
        let enabled = routes.read { feeds in #expect(feeds.isEmpty) }
        #expect(enabled)
    }

    @Test func interpolationAcrossCallbacksAndUnderrun() {
        let feed = BusFeed()
        feed.write([0, 2], frames: 2, channels: 1, sampleRate: 24000)
        var out = [Float](repeating: -1, count: 6)
        feed.render(&out, frames: 3, sampleRate: 48000)
        #expect(out == [0, 0, 1, 1, 2, 2])
        feed.write([4], frames: 1, channels: 1, sampleRate: 24000)
        feed.render(&out, frames: 3, sampleRate: 48000)
        #expect(out == [3, 3, 4, 4, 0, 0])
    }

    @Test func processingOrderAndChannelMapping() {
        let a = BusFeed()
        let b = BusFeed()
        a.process = { data, frames in
            for i in 0..<(frames * 2) { data[i] *= data[i] }
        }
        a.write([1, 2, 3, 4], frames: 2, channels: 2, sampleRate: 24000)
        b.write([1, 2, 3], frames: 3, channels: 1, sampleRate: 48000)
        let mixer = BusMixer(sampleRate: 48000, stereo: (2, 0)) { data, frames in
            for i in 0..<(frames * 2) { data[i] *= 2 }
        }
        mixer.feeds.publish([a, b])
        var out = [Float](repeating: -1, count: 9)
        out.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 3, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            withUnsafeMutablePointer(to: &list) { mixer.render(UnsafeMutableAudioBufferListPointer($0)) }
        }
        #expect(out == [10, 0, 4, 22, 0, 12, 38, 0, 24])
    }

    @Test func queuedFramesKeepTheirOriginalRate() {
        let feed = BusFeed()
        feed.write([1, 2, 3, 4], frames: 4, channels: 1, sampleRate: 96000)
        feed.write([5, 6], frames: 2, channels: 1, sampleRate: 48000)
        var out = [Float](repeating: 0, count: 8)
        feed.render(&out, frames: 4, sampleRate: 48000)
        #expect(out == [1, 1, 3, 3, 5, 5, 6, 6])
    }

    @Test func downsampleAcrossRingWrap() {
        let feed = BusFeed()
        let input = (0..<1024).map(Float.init)
        var out = [Float](repeating: 0, count: 1024)
        for _ in 0..<20 {
            feed.write(input, frames: input.count, channels: 1, sampleRate: 96000)
            feed.render(&out, frames: 512, sampleRate: 48000)
            #expect(out[0] == 0 && out[1023] == 1022)
        }
    }
}
