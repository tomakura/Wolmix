import Foundation
import SwiftUI
import Testing
@testable import Wolmix

@MainActor
struct EditorDeletionTests {
    @Test func comparisonCopiesOnceAndKeepsSeparateUndoHistories() {
        var comparison = EQComparison()
        var a = AutoEQProfile.manualDefault
        let low = AutoEQFilter(type: .lowShelf, frequency: 80, gainDB: 3, q: 1)
        let high = AutoEQFilter(type: .highShelf, frequency: 8000, gainDB: -2, q: 1)
        a.filters = [low, high]
        comparison.history.delete(at: 0, from: &a.filters)
        var b = comparison.switchSide(current: a)
        #expect(b == a)
        #expect(!comparison.history.canUndo)
        b.preampDB = -6
        comparison.history.delete(at: 0, from: &b.filters)

        a = comparison.switchSide(current: b)
        #expect(a.preampDB == 0)
        #expect(comparison.history.undo(in: &a.filters) == 0)
        #expect(a.filters == [low, high])
        b = comparison.switchSide(current: a)
        #expect(b.preampDB == -6)
        #expect(b.filters.isEmpty)
        comparison.history.undo(in: &b.filters)
        #expect(b.filters == [high])
    }

    @Test func pluginUndoRestoresOrderAndStateWithoutRevertingOtherEdits() {
        let first = PluginSlot(format: "AU", identifier: "a", name: "A")
        let second = PluginSlot(format: "AU", identifier: "b", name: "B", state: Data([42]), bypassed: true)
        let third = PluginSlot(format: "AU", identifier: "c", name: "C")
        var slots = [first, second, third]
        var history = DeletionHistory<PluginSlot>()
        history.delete(at: 1, from: &slots)
        history.delete(at: 0, from: &slots)
        slots[0].bypassed = true
        history.undo(in: &slots)
        history.undo(in: &slots)
        #expect(slots.map(\.id) == [first.id, second.id, third.id])
        #expect(slots[1] == second)
        #expect(slots[2].bypassed)
        #expect(!history.canUndo)
    }

    @Test func sessionPreservesComparisonAndUndoAcrossSwitchesAndPurgesDeletedProfiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        #expect(store.selectMix("speaker"))
        let p1 = try #require(store.mixBook.selected["speaker"])
        let p2 = try #require(store.duplicateMix("Studio"))
        let scopeA = MixEditorSession.Scope(uid: "speaker", profileID: p1, appKey: "")
        let scopeB = MixEditorSession.Scope(uid: "speaker", profileID: p2, appKey: "music")

        // Record A/B comparison & EQ deletion undo & plugin deletion undo on scopeA and scopeB
        var eqA = AutoEQProfile.manualDefault
        eqA.filters = [AutoEQFilter(type: .peaking, frequency: 400, gainDB: -3, q: 1)]
        let compA = store.editorSession.comparisonBinding(for: scopeA)
        _ = compA.wrappedValue.switchSide(current: eqA)
        compA.wrappedValue.history.delete(at: 0, from: &eqA.filters)

        var plugins = [PluginSlot(format: "AU", identifier: "id", name: "Comp")]
        let fxB = store.editorSession.pluginHistoryBinding(for: scopeB)
        fxB.wrappedValue.delete(at: 0, from: &plugins)

        // Switching away and reading again preserves both scopes intact.
        #expect(store.editorSession.comparisonBinding(for: scopeA).wrappedValue.isB)
        #expect(store.editorSession.comparisonBinding(for: scopeA).wrappedValue.history.canUndo)
        #expect(store.editorSession.pluginHistoryBinding(for: scopeB).wrappedValue.canUndo)

        // Removing inactive profile p2 purges scopeB without touching scopeA.
        #expect(store.removeInactiveMix(p2))
        #expect(!store.editorSession.pluginHistoryBinding(for: scopeB).wrappedValue.canUndo)
        #expect(store.editorSession.comparisonBinding(for: scopeA).wrappedValue.isB)

        // Full reset purges everything.
        store.resetAllSettings()
        #expect(!store.editorSession.comparisonBinding(for: scopeA).wrappedValue.isB)
        #expect(!store.editorSession.comparisonBinding(for: scopeA).wrappedValue.history.canUndo)
    }
}
