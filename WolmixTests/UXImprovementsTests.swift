import Foundation
import Testing
@testable import Wolmix

@MainActor
struct UXImprovementsTests {
    @Test func pluginGroupingDeduplicatesFormatsAndClassifiesCategories() {
        let descriptors: [PluginDescriptor] = [
            PluginDescriptor(
                format: "AU",
                identifier: "au-insight2",
                name: "Insight 2",
                xml: #"<PLUGIN name="Insight 2" format="AudioUnit" category="Effect" manufacturer="iZotope"/>"#
            ),
            PluginDescriptor(
                format: "VST3",
                identifier: "vst3-insight2",
                name: "Insight 2",
                xml: #"<PLUGIN name="Insight 2" format="VST3" category="Fx|Analyzer" manufacturer="iZotope"/>"#
            ),
            PluginDescriptor(
                format: "VST3",
                identifier: "vst3-deess",
                name: "De-Ess",
                xml: #"<PLUGIN name="De-Ess" format="VST3" category="Fx|Dynamics" manufacturer="Waves"/>"#
            ),
            PluginDescriptor(
                format: "VST3",
                identifier: "vst3-delay",
                name: "Delay",
                xml: #"<PLUGIN name="Delay" format="VST3" category="Fx|Delay" manufacturer="Valhalla"/>"#
            ),
        ]

        let all = PluginGroup.group(descriptors)
        #expect(all.count == 3)
        let insight = all.first { $0.name == "Insight 2" }
        #expect(insight?.variants.count == 2)
        #expect(insight?.preferred.format == "VST3")
        #expect(insight?.category == .spatialAnalysis)
        #expect(insight?.manufacturer == "iZotope")

        #expect(all.first { $0.name == "De-Ess" }?.category == .dynamics)
        #expect(all.first { $0.name == "Delay" }?.category == .reverbDelay)

        let auOnly = PluginGroup.group(descriptors, formatFilter: "AU")
        #expect(auOnly.count == 1)
        #expect(auOnly.first?.preferred.format == "AU")
    }

    @Test func friendlyQuarantineCandidateNamesAreReadable() {
        #expect(
            PluginHost.friendlyCandidateName("/Library/Audio/Plug-Ins/VST3/uaudio_ua_1176.vst3")
            == "uaudio_ua_1176 (VST3)"
        )
        #expect(
            PluginHost.friendlyCandidateName("AudioUnit:Effects/aufx,U3A1,UADx")
            == "UADx · U3A1 (AU)"
        )
    }

    @Test func updateCheckerSemverComparison() {
        #expect(UpdateChecker.isNewer("v1.0.1", than: "1.0.0"))
        #expect(UpdateChecker.isNewer("1.2.0", than: "1.1.9"))
        #expect(UpdateChecker.isNewer("2.0", than: "1.9.9"))
        #expect(!UpdateChecker.isNewer("1.0.0", than: "1.0.0"))
        #expect(!UpdateChecker.isNewer("v0.9.9", than: "1.0.0"))
    }

    @Test func continuousGainMultiplierPersistsAndArchives() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        store.setGainMultiplier(for: "com.apple.Music", to: 1.75)
        #expect(abs(store.getGainMultiplier(for: "com.apple.Music") - 1.75) < 0.0001)

        var mix = MixSnapshot()
        mix.boosts["com.apple.Music"] = 1.75
        mix.eqAutoHeadroom = true
        mix.speakerProtection = true
        let data = try MixArchive(name: "Test", mix: mix).encode()
        let decoded = try MixArchive.read(data)
        #expect(abs((decoded.mix.boosts["com.apple.Music"] ?? 0) - 1.75) < 0.0001)
        #expect(decoded.mix.isEQAutoHeadroomEnabled)
        #expect(decoded.mix.isSpeakerProtectionEnabled)
    }

    @Test func macBuiltInSpeakerDetection() {
        let speaker = AudioDevice(id: 0, uid: "BuiltInSpeakerDevice", name: "MacBook Pro のスピーカー", icon: nil, supportsAutoEQ: false)
        let dac = AudioDevice(id: 0, uid: "AppleUSBAudioEngine:DAC", name: "USB DAC", icon: nil, supportsAutoEQ: true)
        #expect(speaker.isMacBuiltInSpeaker)
        #expect(!dac.isMacBuiltInSpeaker)
    }
}
