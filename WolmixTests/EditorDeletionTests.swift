import Foundation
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
}
