import Foundation
import SwiftUI

/// Bounded undo/redo stack for an editor target (Parametric EQ or FX chain).
struct EditHistory<State: Equatable>: Equatable {
    private var undoStack: [State] = []
    private var redoStack: [State] = []
    let limit: Int

    init(limit: Int = 50) {
        self.limit = limit
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    mutating func record(_ previous: State, replacing next: State) {
        guard previous != next else { return }
        if undoStack.last != previous {
            undoStack.append(previous)
            if undoStack.count > limit { undoStack.removeFirst() }
        }
        redoStack.removeAll()
    }

    mutating func undo(current: State) -> State? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        if redoStack.count > limit { redoStack.removeFirst() }
        return previous
    }

    mutating func redo(current: State) -> State? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        if undoStack.count > limit { undoStack.removeFirst() }
        return next
    }
}

/// Session-scoped editing state for the EQ & FX window so bypassed EQ snapshots
/// and EQ/FX undo-redo stacks survive switching targets, outputs, profiles, tabs,
/// or closing and reopening the window.
@Observable
@MainActor
final class MixEditorSession {
    struct Scope: Hashable {
        let uid: String
        let profileID: UUID
        let appKey: String
    }

    var eqHistories: [Scope: EditHistory<AutoEQProfile>] = [:]
    var eqBypassed: [Scope: AutoEQProfile] = [:]
    var pluginHistories: [Scope: EditHistory<[PluginSlot]>] = [:]

    func eqHistoryBinding(for scope: Scope) -> Binding<EditHistory<AutoEQProfile>> {
        Binding(
            get: { self.eqHistories[scope] ?? EditHistory<AutoEQProfile>() },
            set: { self.eqHistories[scope] = $0 }
        )
    }

    func bypassedBinding(for scope: Scope) -> Binding<AutoEQProfile?> {
        Binding(
            get: { self.eqBypassed[scope] },
            set: { self.eqBypassed[scope] = $0 }
        )
    }

    func pluginHistoryBinding(for scope: Scope) -> Binding<EditHistory<[PluginSlot]>> {
        Binding(
            get: { self.pluginHistories[scope] ?? EditHistory<[PluginSlot]>() },
            set: { self.pluginHistories[scope] = $0 }
        )
    }

    func purgeProfile(_ profileID: UUID) {
        eqHistories = eqHistories.filter { $0.key.profileID != profileID }
        eqBypassed = eqBypassed.filter { $0.key.profileID != profileID }
        pluginHistories = pluginHistories.filter { $0.key.profileID != profileID }
    }

    func purgeAll() {
        eqHistories.removeAll()
        eqBypassed.removeAll()
        pluginHistories.removeAll()
    }
}
