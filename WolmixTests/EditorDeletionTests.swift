import Foundation
import SwiftUI
import Testing
@testable import Wolmix

@MainActor
struct EditorDeletionTests {
    @Test func eqUndoRedoRoundTripAndBranching() {
        var history = EditHistory<AutoEQProfile>()
        var current = AutoEQProfile.manualDefault
        let low = AutoEQFilter(type: .lowShelf, frequency: 80, gainDB: 3, q: 0.71)
        let high = AutoEQFilter(type: .highShelf, frequency: 8000, gainDB: -2, q: 0.71)

        var step1 = current
        step1.filters = [low]
        history.record(current, replacing: step1)
        current = step1

        var step2 = current
        step2.filters = [low, high]
        history.record(current, replacing: step2)
        current = step2

        #expect(history.canUndo)
        #expect(!history.canRedo)

        current = history.undo(current: current)!
        #expect(current.filters == [low])
        #expect(history.canRedo)

        current = history.redo(current: current)!
        #expect(current.filters == [low, high])
        #expect(!history.canRedo)

        // Undo once and make a new edit: redo stack must clear.
        current = history.undo(current: current)!
        var branched = current
        branched.preampDB = -4
        history.record(current, replacing: branched)
        current = branched
        #expect(!history.canRedo)
        #expect(history.undo(current: current)?.preampDB == 0)
    }

    @Test func pluginUndoRedoRestoresOrderAndState() {
        let first = PluginSlot(format: "AU", identifier: "a", name: "A")
        let second = PluginSlot(format: "AU", identifier: "b", name: "B", state: Data([42]), bypassed: true)
        let third = PluginSlot(format: "AU", identifier: "c", name: "C")
        var slots = [first, second, third]
        var history = EditHistory<[PluginSlot]>()

        let afterDelete = [first, third]
        history.record(slots, replacing: afterDelete)
        slots = afterDelete

        var afterSwap = slots
        afterSwap.swapAt(0, 1)
        history.record(slots, replacing: afterSwap)
        slots = afterSwap

        slots = history.undo(current: slots)!
        #expect(slots.map(\.id) == [first.id, third.id])
        slots = history.undo(current: slots)!
        #expect(slots.map(\.id) == [first.id, second.id, third.id])
        #expect(slots[1] == second)
        #expect(!history.canUndo)

        slots = history.redo(current: slots)!
        #expect(slots.map(\.id) == [first.id, third.id])
    }

    @Test func sessionPreservesUndoAcrossSwitchesAndPurgesDeletedProfiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        #expect(store.selectMix("speaker"))
        let p1 = try #require(store.mixBook.selected["speaker"])
        let p2 = try #require(store.duplicateMix("Studio"))
        let scopeA = MixEditorSession.Scope(uid: "speaker", profileID: p1, appKey: "")
        let scopeB = MixEditorSession.Scope(uid: "speaker", profileID: p2, appKey: "music")

        let eqA = AutoEQProfile.manualDefault
        var eqNext = eqA
        eqNext.preampDB = -3
        eqNext.filters = [AutoEQFilter(type: .peaking, frequency: 400, gainDB: -3, q: 1)]
        let histA = store.editorSession.eqHistoryBinding(for: scopeA)
        histA.wrappedValue.record(eqA, replacing: eqNext)

        let plugins = [PluginSlot(format: "AU", identifier: "id", name: "Comp")]
        let fxB = store.editorSession.pluginHistoryBinding(for: scopeB)
        fxB.wrappedValue.record(plugins, replacing: [])

        // Switching away and reading again preserves both scopes intact.
        #expect(store.editorSession.eqHistoryBinding(for: scopeA).wrappedValue.canUndo)
        #expect(store.editorSession.pluginHistoryBinding(for: scopeB).wrappedValue.canUndo)

        // Removing inactive profile p2 purges scopeB without touching scopeA.
        #expect(store.removeInactiveMix(p2))
        #expect(!store.editorSession.pluginHistoryBinding(for: scopeB).wrappedValue.canUndo)
        #expect(store.editorSession.eqHistoryBinding(for: scopeA).wrappedValue.canUndo)

        // Full reset purges everything.
        store.resetAllSettings()
        #expect(!store.editorSession.eqHistoryBinding(for: scopeA).wrappedValue.canUndo)
    }
}
