import Foundation
import SwiftUI

/// Session-scoped editing state for the EQ & FX window so A/B comparisons,
/// bypassed EQ snapshots, and EQ/FX deletion undo stacks survive switching
/// targets, outputs, profiles, tabs, or closing and reopening the window.
@Observable
@MainActor
final class MixEditorSession {
    struct Scope: Hashable {
        let uid: String
        let profileID: UUID
        let appKey: String
    }

    var eqComparisons: [Scope: EQComparison] = [:]
    var eqBypassed: [Scope: AutoEQProfile] = [:]
    var pluginHistories: [Scope: DeletionHistory<PluginSlot>] = [:]

    func comparisonBinding(for scope: Scope) -> Binding<EQComparison> {
        Binding(
            get: { self.eqComparisons[scope] ?? EQComparison() },
            set: { self.eqComparisons[scope] = $0 }
        )
    }

    func bypassedBinding(for scope: Scope) -> Binding<AutoEQProfile?> {
        Binding(
            get: { self.eqBypassed[scope] },
            set: { self.eqBypassed[scope] = $0 }
        )
    }

    func pluginHistoryBinding(for scope: Scope) -> Binding<DeletionHistory<PluginSlot>> {
        Binding(
            get: { self.pluginHistories[scope] ?? DeletionHistory<PluginSlot>() },
            set: { self.pluginHistories[scope] = $0 }
        )
    }

    func purgeProfile(_ profileID: UUID) {
        eqComparisons = eqComparisons.filter { $0.key.profileID != profileID }
        eqBypassed = eqBypassed.filter { $0.key.profileID != profileID }
        pluginHistories = pluginHistories.filter { $0.key.profileID != profileID }
    }

    func purgeAll() {
        eqComparisons.removeAll()
        eqBypassed.removeAll()
        pluginHistories.removeAll()
    }
}
