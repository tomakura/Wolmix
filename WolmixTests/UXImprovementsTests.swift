import AppKit
import Foundation
import SwiftUI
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
        let data = try MixArchive(name: "Test", mix: mix).encode()
        let decoded = try MixArchive.read(data)
        #expect(abs((decoded.mix.boosts["com.apple.Music"] ?? 0) - 1.75) < 0.0001)
        #expect(decoded.mix.isEQAutoHeadroomEnabled)
    }

    @Test func editorKeyboardMonitorHandlesUndoRedoDeleteAndKanaKeyCode() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let host = EditorKeyboardMonitor.HostView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(host)

        var undoCount = 0
        var redoCount = 0
        var deleteCount = 0
        host.update(
            isActive: true,
            onUndo: { undoCount += 1; return true },
            onRedo: { redoCount += 1; return true },
            onDelete: { deleteCount += 1; return true }
        )

        func keyEvent(chars: String, keyCode: UInt16, mods: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: mods,
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                characters: chars,
                charactersIgnoringModifiers: chars,
                isARepeat: false,
                keyCode: keyCode
            ))
        }

        // Standard ⌘Z, Japanese Kana ⌘つ (keyCode 6), ⇧⌘Z, and Delete
        #expect(host.handle(try keyEvent(chars: "z", keyCode: 6, mods: [.command]), in: window))
        #expect(host.handle(try keyEvent(chars: "つ", keyCode: 6, mods: [.command]), in: window))
        #expect(host.handle(try keyEvent(chars: "Z", keyCode: 6, mods: [.command, .shift]), in: window))
        #expect(host.handle(try keyEvent(chars: "\u{7F}", keyCode: 51, mods: []), in: window))
        #expect(undoCount == 2)
        #expect(redoCount == 1)
        #expect(deleteCount == 1)

        // When actively editing an editable NSTextView, shortcuts yield to text input.
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        textView.isEditable = true
        window.contentView?.addSubview(textView)
        window.makeFirstResponder(textView)
        #expect(!host.handle(try keyEvent(chars: "z", keyCode: 6, mods: [.command]), in: window))
        #expect(undoCount == 2)

        // Clicking the EQ plot takes first responder away from the text field so ⌘Z works again.
        let surface = PlotInput.Surface(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        window.contentView?.addSubview(surface)
        window.makeFirstResponder(surface)
        #expect(host.handle(try keyEvent(chars: "z", keyCode: 6, mods: [.command]), in: window))
        #expect(undoCount == 3)
    }

    @Test func resourceOptimizationsDelayBufferAndImageCaches() {
        // MixStrip allocates 512 KB delay buffer lazily only when FX latency compensation > 0 is needed.
        let strip = MixStrip(rate: 48000, master: false)
        strip.update(gain: 1, bypassed: false, profile: nil, plugins: [])
        #expect(!strip.hasAllocatedDelayBuffer)
        strip.compensate(0)
        #expect(!strip.hasAllocatedDelayBuffer)

        var passthrough: [Float] = [0.5, -0.5, 0.25, -0.25]
        strip.render(&passthrough, frames: 2)
        #expect(!strip.hasAllocatedDelayBuffer)
        #expect(passthrough[0] > 0)

        strip.compensate(4)
        #expect(strip.hasAllocatedDelayBuffer)

        // LucideIcon.nsImage and FilterSymbol.menuImage reuse cached NSImage instances.
        let iconA = LucideIcon.nsImage(for: .ellipsis, size: 14)
        let iconB = LucideIcon.nsImage(for: .ellipsis, size: 14)
        #expect(iconA === iconB)

        let filterA = FilterSymbol.menuImage(for: .peaking)
        let filterB = FilterSymbol.menuImage(for: .peaking)
        #expect(filterA === filterB)

        // IconPopUpButton populates native NSMenuItem.image for every item (filter shapes & app icons).
        var selected = AutoEQFilter.FilterType.peaking
        let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
        let coord = IconPopUpButton<AutoEQFilter.FilterType>.Coordinator(
            selection: Binding(get: { selected }, set: { selected = $0 })
        )
        let filterItems = AutoEQFilter.FilterType.allCases.map {
            IconPopUpButton.Item(id: $0, title: $0.displayName, image: FilterSymbol.menuImage(for: $0))
        }
        coord.sync(button: popUp, items: filterItems, selection: .lowShelf)
        #expect(popUp.menu?.items.count == AutoEQFilter.FilterType.allCases.count)
        #expect(popUp.menu?.items.allSatisfy { $0.image != nil } == true)
        #expect(popUp.selectedItem?.title == "Low Shelf")
        #expect(popUp.selectedItem?.image != nil)
    }

    @Test func builtInMidnightBloomParametricPreset() {
        let preset = AutoEQProfile.ManualPreset.all.first { $0.id == "midnight-bloom" }
        #expect(preset != nil)
        #expect(preset?.name == "Midnight Bloom")
        #expect(preset?.profile.preampDB == 0)
        #expect(preset?.profile.filters.count == 6)
        #expect(preset?.profile.filters.first == AutoEQFilter(type: .peaking, frequency: 75, gainDB: 5.5, q: 1.05))
        #expect(preset?.profile.filters.last == AutoEQFilter(type: .highShelf, frequency: 9000, gainDB: 2.5, q: 0.71))
        #expect(preset?.matches(AutoEQProfile.midnightBloom) == true)
        #expect(preset?.matches(AutoEQProfile.manualDefault) == false)
    }
}
