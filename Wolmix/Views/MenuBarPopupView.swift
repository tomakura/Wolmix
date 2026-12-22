// Wolmix/Views/MenuBarPopupView.swift
import AudioToolbox
import SwiftUI
import UniformTypeIdentifiers

struct MenuBarPopupView: View {
    @Bindable var audioEngine: AudioEngine
    @Bindable var deviceVolumeMonitor: DeviceVolumeMonitor

    let permission: AudioRecordingPermission

    /// Accessibility trust state — forwarded to the Settings window for the
    /// media-keys section. Bindable so live re-renders occur when trust flips.
    @Bindable var accessibility: AccessibilityPermissionService

    /// Transient status (offline, suppressionDegraded) for the media-keys banner.
    @Bindable var mediaKeyStatus: MediaKeyStatus

    /// Shared popup visibility flag — mirrored to this service so `MediaKeyMonitor`
    /// can skip HUD display while the popup is the "HUD".
    @Bindable var popupVisibility: PopupVisibilityService

    /// Preview HUD button hook in Settings.
    let hudController: HUDWindowController

    /// Needed so the popup can reconcile the tap state when the user toggles
    /// `mediaKeyControlEnabled` inside Settings. Trust-flip reconciliation is
    /// handled globally via `AccessibilityPermissionService.onTrustChanged`
    /// wired in `WolmixApp.init`.
    let mediaKeyMonitor: MediaKeyMonitor

    /// Memoized sorted output devices - only recomputed when device list or default changes
    @State private var sortedDevices: [AudioDevice] = []

    /// Memoized sorted input devices
    @State private var sortedInputDevices: [AudioDevice] = []

    /// Which device tab is selected (false = output, true = input)
    @State private var showingInputDevices = false

    /// Track which app has its EQ panel expanded (only one at a time)
    /// Uses DisplayableApp.id (String) to work with both active and inactive apps
    @State private var expandedRowID: String?

    /// Debounce EQ toggle to prevent rapid clicks during animation
    @State private var isEQAnimating = false

    /// Track popup visibility to pause VU meter polling when hidden
    @State private var isPopupVisible = true

    /// Error message shown when AutoEQ profile import fails
    @State private var autoEQImportError: String?
    /// Task that auto-clears the import error after 3 seconds
    @State private var importErrorClearTask: Task<Void, Never>?

    /// Memoized paired Bluetooth devices
    @State private var pairedDevices: [PairedBluetoothDevice] = []

    /// Whether Bluetooth hardware is powered on
    @State private var isBluetoothOn = false

    /// Whether edit mode is active (affects both device priority and app visibility)
    @State private var isEditingDevicePriority = false

    /// Tracks which tab was active when edit mode started (for correct save on exit)
    @State private var wasEditingInputDevices = false

    /// Editable copy of device order for drag-and-drop reordering
    @State private var editableDeviceOrder: [AudioDevice] = []

    /// Device whose inline detail panel is expanded in edit mode (nil when
    /// collapsed). Mirrors the `expandedRowID` pattern used for per-app EQ.
    @State private var expandedDeviceUID: String?

    @State var showDevices = false
    @State private var editingDevices = false

    @State private var navModel = PopupKeyboardNavModel()
    /// Logical keyboard-nav selection. Plain @State (not @FocusState) so reads
    /// and writes are synchronous within a single event handler — using
    /// @FocusState here raced with SwiftUI's auto-focus-on-key-window claim
    /// (WWDC23 "SwiftUI cookbook for focus" calls this anti-pattern). A single
    /// focusable anchor on the popup body root receives key events; rows
    /// render their selection state purely from this @State value.
    @State private var selectedRow: PopupKeyboardNavModel.RowID? = nil
    /// True once the user presses any nav-vocabulary key. Gates the row-highlight
    /// visual so a fresh popup opens clean even though `selectedRow` may be set.
    @State private var hasKeyboardEngaged: Bool = false
    /// `.onKeyPress` only fires when the modifier-owning view (or a focused
    /// descendant) has focus, so the body root holds a focus anchor.
    @FocusState private var anchorFocused: Bool
    /// Owns keyboard percentage entry (buffer + commit/restore signals), broadcast to
    /// rows via the environment. First responder stays on the nav anchor throughout.
    @State private var textEntry = PopupTextEntryCoordinator()

    @Environment(\.openSettings) private var openSettings

    // MARK: - Resolved Dimensions

    private func layoutModeButton(
        icon: LucideIconName,
        isSelected: Bool,
        label: LocalizedStringKey,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            LucideIcon(name: icon, size: 13)
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(width: 26, height: 18)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isSelected ? Color.primary.opacity(0.18) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    private var popupDimensions: PopupDimensions {
        audioEngine.settingsManager.appSettings.popupSize.dimensions
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: 10) {
                Picker("Wolmix", selection: $showDevices) {
                    Text("ミキサー").tag(false)
                    Text("Devices").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                if !showDevices {
                    HStack(spacing: 2) {
                        layoutModeButton(
                            icon: .slidersHorizontal,
                            isSelected: !audioEngine.settingsManager.appSettings.popupShowAllOutputs,
                            label: "単一出力表示に切り替え"
                        ) {
                            audioEngine.settingsManager.appSettings.popupShowAllOutputs = false
                        }
                        layoutModeButton(
                            icon: .layoutList,
                            isSelected: audioEngine.settingsManager.appSettings.popupShowAllOutputs,
                            label: "すべての出力を並べて表示（EarTrumpet風）"
                        ) {
                            audioEngine.settingsManager.appSettings.popupShowAllOutputs = true
                        }
                    }
                    .padding(2)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
                Spacer()
                settingsButton
            }
            Divider()
            if showDevices {
                HStack {
                    deviceTabsHeader
                    Spacer()
                    if isEditingDevicePriority {
                        Text("Drag or type a number to set priority").font(.caption).foregroundStyle(.secondary)
                    } else if let uid = currentDefaultDeviceUID(),
                              let device = (showingInputDevices ? sortedInputDevices : sortedDevices)
                                .first(where: { $0.uid == uid }) {
                        Text(device.name)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    editPriorityButton
                }
            } else if !audioEngine.settingsManager.appSettings.popupShowAllOutputs {
                let book = audioEngine.settingsManager.mixBook
                if let uid = book.current, let device = audioEngine.outputDevices.first(where: { $0.uid == uid }),
                   let slot = book.active(uid) {
                    MixControls(engine: audioEngine, device: device, slot: slot, isVisible: isPopupVisible).id(slot.id)
                    Divider()
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    mainContent(scrollProxy: proxy)
                }
                .scrollIndicators(.automatic)
                .scrollIndicatorsFlash(onAppear: true)
                .frame(maxHeight: min(popupDimensions.maxContentHeight, max(180, (NSScreen.main?.visibleFrame.height ?? 900) - 230)))
                .onChange(of: selectedRow) { _, newFocus in
                    guard let newFocus else { return }
                    withAnimation(DesignTokens.Animation.hover) {
                        proxy.scrollTo(newFocus, anchor: .center)
                    }
                }
            }
        }
        .padding(popupDimensions.contentPadding)
        .frame(width: popupDimensions.width)
        .background(
            WindowAppearanceBridge(appearance: audioEngine.settingsManager.appSettings.appearance.nsAppearance)
                .frame(width: 0, height: 0)
        )
        .darkGlassBackground()
        .preferredColorScheme(audioEngine.settingsManager.appSettings.appearance.swiftUIColorScheme)
        .environment(\.appearancePreference, audioEngine.settingsManager.appSettings.appearance)
        .onAppear {
            updateSortedDevices()
            updateSortedInputDevices()
            pairedDevices = audioEngine.bluetoothDeviceMonitor.pairedDevices
            isBluetoothOn = audioEngine.bluetoothDeviceMonitor.isBluetoothOn
            // popupVisibility.isVisible is driven by the filtered NSWindow key
            // notifications below, not by .onAppear — SwiftUI mounts this view
            // before the popup is actually shown, and setting isVisible here
            // would suppress the HUD on the first media key at cold launch.
        }
        .onChange(of: audioEngine.outputDevices) { _, _ in
            if editingDevices && isEditingDevicePriority && !wasEditingInputDevices {
                mergeDeviceChanges(from: audioEngine.outputDevices)
            }
            updateSortedDevices()
            syncNavOrder()
        }
        .onChange(of: audioEngine.inputDevices) { _, _ in
            if editingDevices && isEditingDevicePriority && wasEditingInputDevices {
                mergeDeviceChanges(from: audioEngine.inputDevices)
            }
            updateSortedInputDevices()
            syncNavOrder()
        }
        .background {
            Group {
                Button("ミキサー") { showDevices = false }.keyboardShortcut("1", modifiers: .command)
                Button("Devices") { showDevices = true }.keyboardShortcut("2", modifiers: .command)
            }.hidden()
        }
        .onChange(of: showDevices) { _, _ in
            exitEditModeSaving()
            textEntry.buffer = nil
            selectedRow = nil
            hasKeyboardEngaged = false
            syncNavOrder()
        }
        .onChange(of: showingInputDevices) { _, _ in
            exitEditModeSaving()
            syncNavOrder()
            if hasKeyboardEngaged {
                selectedRow = navModel.defaultFocus(defaultOutputUID: currentDefaultDeviceUID())
            }
        }
        .onChange(of: permission.status) { _, _ in syncNavOrder() }
        .onChange(of: audioEngine.displayableApps.map(\.id)) { _, _ in
            syncNavOrder()
        }
        .onChange(of: isEditingDevicePriority) { _, editing in
            if editing {
                selectedRow = nil
                hasKeyboardEngaged = false
            }
            syncNavOrder()
        }
        .onChange(of: audioEngine.bluetoothDeviceMonitor.pairedDevices) { _, newValue in
            pairedDevices = newValue
        }
        .onChange(of: audioEngine.bluetoothDeviceMonitor.isBluetoothOn) { _, newValue in
            isBluetoothOn = newValue
        }
        .onChange(of: deviceVolumeMonitor.defaultDeviceID) { _, _ in
            updateSortedDevices()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            // Global notification — fires for every window in the process. Filter to
            // FluidMenuBarExtra's popup window so unrelated windows (the HID-tap
            // primer, NSAlert panels, etc.) don't mark the popup as visible and
            // suppress the HUD.
            guard let window = notification.object as? NSWindow,
                  String(describing: type(of: window)).contains("FluidMenuBarExtra")
            else { return }
            isPopupVisible = true
            popupVisibility.isVisible = true
            audioEngine.bluetoothDeviceMonitor.refresh()
            syncNavOrder()
            hasKeyboardEngaged = false
            selectedRow = nil
            anchorFocused = true
            textEntry.buffer = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { notification in
            guard let window = notification.object as? NSWindow,
                  String(describing: type(of: window)).contains("FluidMenuBarExtra")
            else { return }
            isPopupVisible = false
            popupVisibility.isVisible = false
            hasKeyboardEngaged = false
            selectedRow = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            // SwiftUI Menu tracking (e.g. sample-rate picker in the device
            // inspector) makes the popup window resign key without deactivating
            // the app. Only treat app-level deactivation as a real dismiss so
            // in-popup pickers don't collapse edit mode.
            exitEditModeSaving()
        }
        // Single focus anchor on the body root. `.onKeyPress` only fires when
        // the modifier-owning view (or a focused descendant) has focus, so the
        // anchor must claim it on popup open. `.focusEffectDisabled` suppresses
        // the OS-drawn focus ring around the entire popup.
        .focusable()
        .focusEffectDisabled()
        .focused($anchorFocused)
        // [.down, .repeat] is required so holding a key keeps moving the
        // selection or adjusting volume — `.down` alone fires once per press.
        .onKeyPress(phases: [.down, .repeat]) { keyPress in
            handleKeyPress(keyPress)
        }
        .environment(textEntry)
        .onChange(of: textEntry.navRestoreNonce) { _, _ in
            // A mouse-driven field edit ended; reclaim nav focus so arrows/Return work.
            anchorFocused = true
        }
        .background {
            Button("") { handleEscape() }
                .keyboardShortcut(.escape, modifiers: [])
                .hidden()
        }
    }

    // MARK: - Edit Priority Button

    /// Edit priority button — pencil ↔ checkmark, styled to match settingsButton
    private var editPriorityButton: some View {
        Button {
            toggleDevicePriorityEdit()
        } label: {
            HStack(spacing: 4) {
                LucideIcon(
                    name: isEditingDevicePriority ? .check : (showDevices ? .arrowUpDown : .slidersHorizontal),
                    size: 12
                )
                Text(
                    isEditingDevicePriority
                        ? LocalizedStringKey("完了")
                        : (showDevices ? LocalizedStringKey("並べ替え") : LocalizedStringKey("アプリを編集"))
                )
            }
            .font(.system(size: 11, weight: isEditingDevicePriority ? .semibold : .medium))
            .foregroundStyle(isEditingDevicePriority ? DesignTokens.Colors.accentPrimary : DesignTokens.Colors.interactiveDefault)
            .padding(.horizontal, 6)
            .frame(minHeight: DesignTokens.Dimensions.minTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: isEditingDevicePriority)
        .help(isEditingDevicePriority ? "Done reordering" : (showDevices ? "Reorder devices" : "アプリを編集"))
    }

    // MARK: - Settings Button

    private var settingsButton: some View {
        Button {
            openSettingsWindow()
        } label: {
            LucideIcon(name: .settings, size: 15)
                .foregroundStyle(DesignTokens.Colors.interactiveDefault)
                .frame(
                    minWidth: DesignTokens.Dimensions.minTouchTarget,
                    minHeight: DesignTokens.Dimensions.minTouchTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
        .help("設定を開く")
    }

    /// Handles Escape key: closes EQ first, then dismisses the popup.
    /// Escape order: expanded device detail → edit mode → expanded app EQ →
    /// popup dismiss. Expanded device detail is checked before
    /// `isEditingDevicePriority` so Escape collapses the row first rather than
    /// tearing down edit mode entirely.
    private func handleEscape() {
        // The hidden Escape keyboardShortcut button can win over `.onKeyPress`, so an
        // in-progress keyboard entry is cancelled here too.
        if textEntry.buffer != nil {
            textEntry.buffer = nil
            return
        }
        if expandedDeviceUID != nil {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                expandedDeviceUID = nil
            }
        } else if isEditingDevicePriority {
            toggleDevicePriorityEdit()
        } else if expandedRowID != nil {
            // Collapse any expanded app EQ panel
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                expandedRowID = nil
            }
        } else {
            NSApp.keyWindow?.resignKey()
        }
    }

    private func openSettingsWindow() {
        exitEditModeSaving()
        NSApp.keyWindow?.resignKey()
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }

    // MARK: - Main Content

    @ViewBuilder
    private func mainContent(scrollProxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            if showDevices {
                devicesSection
            } else if audioEngine.settingsManager.appSettings.popupShowAllOutputs {
                allOutputsSection(scrollProxy: scrollProxy)
            } else {
                appsSection(scrollProxy: scrollProxy)
            }
        }
    }

    private var deviceTabsHeader: some View {
        Picker("Devices", selection: $showingInputDevices) {
            Text("出力").tag(false)
            Text("入力").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 126)
    }

    // MARK: - Subviews

    @ViewBuilder
    private var devicesSection: some View {
        devicesContent
    }

    private var devicesContent: some View {
        VStack(spacing: 0) {
            if isEditingDevicePriority {
                // Edit mode: drag-and-drop reordering (works for both output and input)
                let defaultDeviceID = showingInputDevices
                    ? deviceVolumeMonitor.defaultInputDeviceID
                    : deviceVolumeMonitor.defaultDeviceID
                ForEach(Array(editableDeviceOrder.enumerated()), id: \.element.uid) { index, device in
                    editableDeviceRow(device: device, index: index, defaultDeviceID: defaultDeviceID)
                }

                // Paired Bluetooth devices (output tab only)
                if !showingInputDevices {
                    if audioEngine.bluetoothDeviceMonitor.needsAuthorization {
                        Button("Bluetooth機器を探す") { audioEngine.bluetoothDeviceMonitor.refresh(userInitiated: true) }
                    } else if !isBluetoothOn {
                        Text("Turn on Bluetooth to connect devices")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, DesignTokens.Spacing.xs)
                    } else {
                        // Filter out any device already in the output list (handles
                        // IOBluetooth/CoreAudio timing desync where both report the device).
                        let connectedNames = Set(editableDeviceOrder.map(\.name))
                        let filteredPaired = pairedDevices.filter { !connectedNames.contains($0.name) }
                        if !filteredPaired.isEmpty {
                            SectionHeader(title: "Paired")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, DesignTokens.Spacing.xs)

                            ForEach(filteredPaired) { device in
                                PairedDeviceRow(
                                    device: device,
                                    isConnecting: audioEngine.bluetoothDeviceMonitor.connectingIDs.contains(device.id),
                                    errorMessage: audioEngine.bluetoothDeviceMonitor.connectionErrors[device.id],
                                    onConnect: {
                                        audioEngine.bluetoothDeviceMonitor.connect(device: device)
                                    }
                                )
                            }
                        }
                    }
                }
            } else if showingInputDevices {
                ForEach(sortedInputDevices) { device in
                    InputDeviceRow(
                        device: device,
                        isDefault: device.id == deviceVolumeMonitor.defaultInputDeviceID,
                        volume: deviceVolumeMonitor.inputVolumes[device.id] ?? 1.0,
                        isMuted: deviceVolumeMonitor.inputMuteStates[device.id] ?? false,
                        onSetDefault: {
                            audioEngine.setLockedInputDevice(device)
                        },
                        onVolumeChange: { volume in
                            deviceVolumeMonitor.setInputVolume(for: device.id, to: volume)
                        },
                        onMuteToggle: {
                            let currentMute = deviceVolumeMonitor.inputMuteStates[device.id] ?? false
                            deviceVolumeMonitor.setInputMute(for: device.id, to: !currentMute)
                        },
                        isFocused: hasKeyboardEngaged && selectedRow == .device(uid: device.uid),
                        iconOverrideSymbol: audioEngine.settingsManager.getDeviceIconOverride(for: device.uid)
                    )
                    .id(PopupKeyboardNavModel.RowID.device(uid: device.uid))
                }
            } else {
                ForEach(sortedDevices) { device in
                    let selection = audioEngine.getAutoEQSelection(for: device.uid)
                    let profileName: String? = {
                        guard let sel = selection else { return nil }
                        return audioEngine.autoEQProfileManager.profile(for: sel.profileID)?.name
                            ?? audioEngine.autoEQProfileManager.catalogEntry(for: sel.profileID)?.name
                    }()

                    DeviceRow(
                        device: device,
                        isDefault: device.id == deviceVolumeMonitor.defaultDeviceID,
                        volume: deviceVolumeMonitor.volumes[device.id] ?? 1.0,
                        isMuted: deviceVolumeMonitor.muteStates[device.id] ?? false,
                        volumeBackend: audioEngine.outputVolumeBackend(for: device.id),
                        onSetDefault: {
                            audioEngine.setDefaultOutputDevice(device.id)
                        },
                        onVolumeChange: { volume in
                            deviceVolumeMonitor.setVolume(for: device.id, to: volume)
                        },
                        onMuteToggle: {
                            let currentMute = deviceVolumeMonitor.muteStates[device.id] ?? false
                            deviceVolumeMonitor.setMute(for: device.id, to: !currentMute)
                        },
                        autoEQProfileName: profileName,
                        autoEQEnabled: selection?.isEnabled ?? false,
                        onAutoEQToggle: { enabled in
                            audioEngine.setAutoEQEnabled(for: device.uid, enabled: enabled)
                        },
                        autoEQProfileManager: audioEngine.autoEQProfileManager,
                        autoEQSelection: selection,
                        autoEQFavoriteIDs: audioEngine.settingsManager.favoriteAutoEQProfileIDs,
                        onAutoEQSelect: { profile in
                            audioEngine.setAutoEQProfile(for: device.uid, profileID: profile?.id)
                        },
                        onAutoEQImport: {
                            importAutoEQFile(for: device.uid)
                        },
                        onAutoEQToggleFavorite: { id in
                            if audioEngine.settingsManager.isAutoEQFavorite(id: id) {
                                audioEngine.settingsManager.unfavoriteAutoEQProfile(id: id)
                            } else {
                                audioEngine.settingsManager.favoriteAutoEQProfile(id: id)
                            }
                        },
                        autoEQImportError: autoEQImportError,
                        autoEQPreampEnabled: audioEngine.autoEQPreampEnabled,
                        onAutoEQPreampToggle: {
                            audioEngine.setAutoEQPreampEnabled(!audioEngine.autoEQPreampEnabled)
                        },
                        isFocused: hasKeyboardEngaged && selectedRow == .device(uid: device.uid),
                        iconOverrideSymbol: audioEngine.settingsManager.getDeviceIconOverride(for: device.uid)
                    )
                    .id(PopupKeyboardNavModel.RowID.device(uid: device.uid))
                }

            }
        }
    }

    /// Builds a single row for the priority-edit list. Extracted from
    /// `devicesContent` because the inline expression exceeded Swift's
    /// type-check budget once hide + expand + drop-destination were combined.
    @ViewBuilder
    private func editableDeviceRow(
        device: AudioDevice,
        index: Int,
        defaultDeviceID: AudioDeviceID
    ) -> some View {
        let isDeviceHidden = showingInputDevices
            ? audioEngine.settingsManager.isInputDeviceHidden(device.uid)
            : audioEngine.settingsManager.isOutputDeviceHidden(device.uid)

        DeviceEditRow(
            device: device,
            iconOverrideSymbol: audioEngine.settingsManager.getDeviceIconOverride(for: device.uid),
            priorityIndex: index,
            isDefault: device.id == defaultDeviceID,
            isInputDevice: showingInputDevices,
            deviceCount: editableDeviceOrder.count,
            isExpanded: expandedDeviceUID == device.uid,
            isHidden: isDeviceHidden,
            onReorder: { newIndex in
                guard let fromIndex = editableDeviceOrder.firstIndex(where: { $0.uid == device.uid }) else { return }
                guard newIndex != fromIndex, newIndex >= 0, newIndex < editableDeviceOrder.count else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    editableDeviceOrder.move(
                        fromOffsets: IndexSet(integer: fromIndex),
                        toOffset: newIndex > fromIndex ? newIndex + 1 : newIndex
                    )
                }
            },
            onToggleExpand: {
                // Input devices have no per-device detail to show —
                // only output devices carry a volume-tier override.
                guard !showingInputDevices else { return }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    expandedDeviceUID = (expandedDeviceUID == device.uid) ? nil : device.uid
                }
            },
            onToggleHidden: {
                if showingInputDevices {
                    audioEngine.settingsManager.toggleInputDeviceHidden(uid: device.uid)
                } else {
                    audioEngine.settingsManager.toggleOutputDeviceHidden(uid: device.uid)
                }
            },
            onIconSelect: { symbol in
                audioEngine.settingsManager.setDeviceIconOverride(for: device.uid, to: symbol)
            },
            expandedContent: {
                // Only render when actually expanded. Input devices skip
                // the expand, so this is never hit for them.
                if !showingInputDevices && expandedDeviceUID == device.uid {
                    DeviceDetailSheet(
                        device: device,
                        transportType: device.id.readTransportType(),
                        autoDetectedTier: deviceVolumeMonitor.autoDetectedOutputVolumeBackend(for: device.id),
                        currentOverride: audioEngine.settingsManager.getDeviceVolumeTierOverride(for: device.uid),
                        onOverrideChange: { newTier in
                            audioEngine.settingsManager.setDeviceVolumeTierOverride(for: device.uid, to: newTier)
                            deviceVolumeMonitor.applyTierOverrideChange(for: device.id)
                        },
                        onDismiss: {}
                    )
                }
            }
        )
        .draggable(device.uid) {
            Text(device.name)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
        }
        .dropDestination(for: String.self) { droppedUIDs, _ in
            guard let droppedUID = droppedUIDs.first,
                  let fromIndex = editableDeviceOrder.firstIndex(where: { $0.uid == droppedUID }),
                  let toIndex = editableDeviceOrder.firstIndex(where: { $0.uid == device.uid }),
                  fromIndex != toIndex else { return false }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                editableDeviceOrder.move(fromOffsets: IndexSet(integer: fromIndex), toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex)
            }
            return true
        }
    }

    @ViewBuilder
    private var emptyStateView: some View {
        HStack {
            Spacer()
            VStack(spacing: DesignTokens.Spacing.sm) {
                LucideIcon(name: .volumeX, size: 26, strokeWidth: 1.6)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                Text("No apps playing audio")
                    .font(.callout)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)

                let ignoredCount = audioEngine.settingsManager.getIgnoredAppInfo().count
                if ignoredCount > 0 {
                    Text("\(ignoredCount) ignored · edit to manage")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
            }
            Spacer()
        }
        .padding(.vertical, DesignTokens.Spacing.xl)
    }

    @ViewBuilder
    private func appsSection(scrollProxy: ScrollViewProxy) -> some View {
        HStack {
            SectionHeader(title: "Apps")
            Spacer()
            let ignoredCount = audioEngine.settingsManager.getIgnoredAppInfo().count
            if ignoredCount > 0 && !isEditingDevicePriority {
                Text("\(ignoredCount) ignored")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            if permission.status == .authorized {
                editPriorityButton
            }
        }
        .padding(.bottom, DesignTokens.Spacing.xs)

        if permission.status != .authorized {
            PermissionBannerView(permission: permission)
        } else if isEditingDevicePriority {
            appEditModeContent
        } else if audioEngine.displayableApps.isEmpty {
            emptyStateView
        } else {
            appsContent(scrollProxy: scrollProxy)
        }
    }

    // MARK: - EarTrumpet-style All-Outputs View

    @ViewBuilder
    private func allOutputsSection(scrollProxy: ScrollViewProxy) -> some View {
        HStack {
            SectionHeader(title: "全出力ミキサー")
            Spacer()
            if permission.status == .authorized {
                editPriorityButton
            }
        }
        .padding(.bottom, DesignTokens.Spacing.xs)

        if permission.status != .authorized {
            PermissionBannerView(permission: permission)
        } else if isEditingDevicePriority {
            appEditModeContent
        } else {
            let presets = audioEngine.settingsManager.getUserPresets()
            let defaultUID = deviceVolumeMonitor.defaultDeviceUID
            VStack(alignment: .leading, spacing: 10) {
                ForEach(sortedDevices) { device in
                    let deviceApps = appsRouted(to: device.uid, defaultUID: defaultUID)
                    allOutputDeviceCard(device: device, apps: deviceApps, userPresets: presets, scrollProxy: scrollProxy)
                }
                let disconnectedApps = appsWithDisconnectedOutputs(defaultUID: defaultUID)
                if !disconnectedApps.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            LucideIcon(name: .alertTriangle, size: 12)
                                .foregroundStyle(DesignTokens.Colors.warningText)
                            Text("未接続の出力（待機中）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(DesignTokens.Colors.warningText)
                        }
                        ForEach(disconnectedApps) { displayableApp in
                            allOutputsAppRow(displayableApp: displayableApp, outputUID: audioEngine.settingsManager.mixBook.current ?? "", userPresets: presets, scrollProxy: scrollProxy)
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func appsRouted(to uid: String, defaultUID: String?) -> [DisplayableApp] {
        audioEngine.displayableApps.filter { item in
            switch item {
            case .active(let app):
                let mode = audioEngine.getDeviceSelectionMode(for: app)
                if mode == .multi {
                    return audioEngine.getSelectedDeviceUIDs(for: app).contains(uid)
                }
                let target = audioEngine.isConfiguredFollowingDefault(for: app)
                    ? defaultUID
                    : audioEngine.configuredDeviceUID(for: app)
                return target == uid
            case .pinnedInactive(let info):
                let id = info.persistenceIdentifier
                let mode = audioEngine.getDeviceSelectionModeForInactive(identifier: id)
                if mode == .multi {
                    return audioEngine.getSelectedDeviceUIDsForInactive(identifier: id).contains(uid)
                }
                let target = audioEngine.isFollowingDefaultForInactive(identifier: id)
                    ? defaultUID
                    : audioEngine.getDeviceRoutingForInactive(identifier: id)
                return target == uid
            }
        }
    }

    private func appsWithDisconnectedOutputs(defaultUID: String?) -> [DisplayableApp] {
        let connected = Set(audioEngine.outputDevices.map(\.uid))
        return audioEngine.displayableApps.filter { item in
            switch item {
            case .active(let app):
                let missing = audioEngine.missingFixedOutputUIDs(for: app.persistenceIdentifier)
                let live = audioEngine.liveOutputUIDs(for: app)
                return !missing.isEmpty && live.allSatisfy { !connected.contains($0) }
            case .pinnedInactive(let info):
                let id = info.persistenceIdentifier
                let mode = audioEngine.getDeviceSelectionModeForInactive(identifier: id)
                if mode == .multi {
                    let uids = audioEngine.getSelectedDeviceUIDsForInactive(identifier: id)
                    return !uids.isEmpty && uids.allSatisfy { !connected.contains($0) }
                }
                guard !audioEngine.isFollowingDefaultForInactive(identifier: id),
                      let target = audioEngine.getDeviceRoutingForInactive(identifier: id) else { return false }
                return !connected.contains(target)
            }
        }
    }

    @ViewBuilder
    private func allOutputDeviceCard(
        device: AudioDevice,
        apps: [DisplayableApp],
        userPresets: [UserEQPreset],
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let tier = audioEngine.outputVolumeBackend(for: device.id)
        let software = tier == .software
        let volume = deviceVolumeMonitor.volumes[device.id].map { VolumeMapping.sliderFraction(forSystemGain: $0, tier: tier) }
        let deviceMuted = deviceVolumeMonitor.muteStates[device.id] == true
        let isSilent = volume.map(DeviceRow.displaysZero) ?? false
        let sliderFraction = Binding<Double>(
            get: { volume ?? 1 },
            set: { next in
                DeviceRow.applySliderChange(
                    next,
                    backend: tier,
                    isMuted: deviceMuted,
                    onVolumeChange: { deviceVolumeMonitor.setVolume(for: device.id, to: $0) },
                    onMuteToggle: {
                        deviceVolumeMonitor.setMute(for: device.id, to: false)
                        audioEngine.refreshMixGraph()
                    }
                )
            }
        )
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let icon = DeviceIconResolver.displayIcon(
                    overrideSymbol: audioEngine.settingsManager.deviceIconOverrides[device.uid],
                    automatic: device.icon,
                    deviceName: device.name
                ) {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 18, height: 18)
                } else {
                    LucideIcon(name: .speaker, size: 15)
                }
                Text(device.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .help(device.name)
                Spacer(minLength: 4)
                if deviceVolumeMonitor.defaultDeviceUID != device.uid {
                    Button("既定にする") {
                        audioEngine.setDefaultOutputDevice(device.id)
                    }
                    .controlSize(.mini)
                }
                Button("EQ / FX") {
                    audioEngine.activateMix(device.uid)
                    MixWindow.show(audioEngine)
                }
                .controlSize(.mini)
            }

            HStack(spacing: 8) {
                MuteButton(isMuted: deviceMuted || isSilent, levelFraction: volume ?? 1) {
                    deviceVolumeMonitor.setMute(for: device.id, to: !deviceMuted)
                    audioEngine.refreshMixGraph()
                }
                .disabled((!software && volume == nil) || (!deviceMuted && isSilent))

                VStack(spacing: 2) {
                    LiquidGlassSlider(value: sliderFraction)
                        .opacity(deviceMuted || isSilent ? 0.5 : 1.0)
                        .disabled(!software && volume == nil)
                        .scrollWheelStep(sliderFraction, in: 0.0...1.0)
                    StereoMeter(source: isPopupVisible && !deviceMuted && !isSilent ? MeterSource(uid: device.uid) {
                        audioEngine.strip(uid: device.uid, appKey: nil)?.takePeaks() ?? .zero
                    } : nil)
                }

                Text(volume.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—")
                    .font(.system(size: 11).monospacedDigit())
                    .frame(width: 36, alignment: .trailing)
            }

            if !apps.isEmpty {
                Divider()
                ForEach(apps) { displayableApp in
                    allOutputsAppRow(displayableApp: displayableApp, outputUID: device.uid, userPresets: userPresets, scrollProxy: scrollProxy)
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func allOutputsAppRow(
        displayableApp: DisplayableApp,
        outputUID: String,
        userPresets: [UserEQPreset],
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let store = audioEngine.settingsManager
        let mix = store.snapshot(for: outputUID)
        let ensureEditing: () -> Void = {
            if !outputUID.isEmpty && store.mixBook.current != outputUID {
                audioEngine.activateMix(outputUID)
            }
        }
        switch displayableApp {
        case .active(let app):
            let key = app.persistenceIdentifier
            let deviceUID = audioEngine.configuredDeviceUID(for: app) ?? outputUID
            let eq = mix.curves[key] ?? .flat
            let paramActive = mix.appManual?[key] != nil && mix.disabledManualApps?.contains(key) != true
            AppRow(
                app: app,
                volume: mix.volumes[key] ?? store.appSettings.defaultNewAppVolume,
                devices: sortedDevices,
                allConnectedDevices: audioEngine.outputDevices,
                deviceIconOverrides: store.deviceIconOverrides,
                knownDeviceNames: store.settings.knownDeviceNames,
                selectedDeviceUID: deviceUID,
                selectedDeviceUIDs: audioEngine.getSelectedDeviceUIDs(for: app),
                isFollowingDefault: audioEngine.isConfiguredFollowingDefault(for: app),
                defaultDeviceUID: deviceVolumeMonitor.defaultDeviceUID,
                deviceSelectionMode: audioEngine.getDeviceSelectionMode(for: app),
                isMuted: mix.mutes[key] ?? false,
                boost: BoostLevel(rawValue: mix.boosts[key] ?? 1.0) ?? .x1,
                gainMultiplier: max(1.0, min(4.0, mix.boosts[key] ?? 1.0)),
                onBoostChange: { boost in
                    ensureEditing()
                    audioEngine.setBoost(for: app, to: boost)
                },
                onGainMultiplierChange: { mult in
                    ensureEditing()
                    audioEngine.setGainMultiplier(for: app, to: mult)
                },
                meter: isPopupVisible ? MeterSource(uid: outputUID) {
                    audioEngine.takeAppPeaks(pid: app.id, uid: outputUID)
                } : nil,
                onVolumeChange: { volume in
                    ensureEditing()
                    audioEngine.setVolume(for: app, to: volume)
                },
                onMuteChange: { muted in
                    ensureEditing()
                    audioEngine.setMute(for: app, to: muted)
                },
                onDeviceSelected: { audioEngine.setDevice(for: app, deviceUID: $0) },
                onDevicesSelected: { audioEngine.setSelectedDeviceUIDs(for: app, to: $0) },
                onDeviceModeChange: { audioEngine.setDeviceSelectionMode(for: app, to: $0) },
                onSelectFollowDefault: { audioEngine.setDevice(for: app, deviceUID: nil) },
                onAppActivate: { activateApp(pid: app.id, bundleID: app.bundleID) },
                eqSettings: eq,
                userPresets: userPresets,
                onEQChange: { settings in
                    ensureEditing()
                    audioEngine.setEQSettings(settings, for: app)
                },
                onUserPresetSelected: { userPreset in
                    ensureEditing()
                    var current = audioEngine.getEQSettings(for: app)
                    current.bandGains = userPreset.settings.bandGains
                    audioEngine.setEQSettings(current, for: app)
                },
                onSavePreset: { name, settings in store.createUserPreset(name: name, settings: settings) },
                onDeleteUserPreset: { store.deleteUserPreset(id: $0) },
                onRenameUserPreset: { store.updateUserPreset(id: $0, name: $1) },
                isEQExpanded: expandedRowID == "\(outputUID):\(displayableApp.id)",
                isParametricEQActive: paramActive,
                onEQToggle: { toggleEQ(for: "\(outputUID):\(displayableApp.id)", scrollProxy: scrollProxy) },
                onOpenParametricEQ: {
                    ensureEditing()
                    MixWindow.show(audioEngine, appKey: key)
                },
                isFocused: false
            )
        case .pinnedInactive(let info):
            let key = info.persistenceIdentifier
            let eq = mix.curves[key] ?? .flat
            let paramActive = mix.appManual?[key] != nil && mix.disabledManualApps?.contains(key) != true
            InactiveAppRow(
                appInfo: info,
                icon: displayableApp.icon,
                volume: mix.volumes[key] ?? store.appSettings.defaultNewAppVolume,
                devices: sortedDevices,
                allConnectedDevices: audioEngine.outputDevices,
                deviceIconOverrides: store.deviceIconOverrides,
                knownDeviceNames: store.settings.knownDeviceNames,
                selectedDeviceUID: audioEngine.getDeviceRoutingForInactive(identifier: key),
                selectedDeviceUIDs: audioEngine.getSelectedDeviceUIDsForInactive(identifier: key),
                isFollowingDefault: audioEngine.isFollowingDefaultForInactive(identifier: key),
                defaultDeviceUID: deviceVolumeMonitor.defaultDeviceUID,
                deviceSelectionMode: audioEngine.getDeviceSelectionModeForInactive(identifier: key),
                isMuted: mix.mutes[key] ?? false,
                boost: BoostLevel(rawValue: mix.boosts[key] ?? 1.0) ?? .x1,
                gainMultiplier: max(1.0, min(4.0, mix.boosts[key] ?? 1.0)),
                onBoostChange: { boost in
                    ensureEditing()
                    audioEngine.setBoostForInactive(identifier: key, to: boost)
                },
                onGainMultiplierChange: { mult in
                    ensureEditing()
                    audioEngine.setGainMultiplierForInactive(identifier: key, to: mult)
                },
                onVolumeChange: { volume in
                    ensureEditing()
                    audioEngine.setVolumeForInactive(identifier: key, to: volume)
                },
                onMuteChange: { muted in
                    ensureEditing()
                    audioEngine.setMuteForInactive(identifier: key, to: muted)
                },
                onDeviceSelected: { audioEngine.setDeviceRoutingForInactive(identifier: key, deviceUID: $0) },
                onDevicesSelected: { audioEngine.setSelectedDeviceUIDsForInactive(identifier: key, to: $0) },
                onDeviceModeChange: { audioEngine.setDeviceSelectionModeForInactive(identifier: key, to: $0) },
                onSelectFollowDefault: { audioEngine.setDeviceRoutingForInactive(identifier: key, deviceUID: nil) },
                eqSettings: eq,
                userPresets: userPresets,
                onEQChange: { settings in
                    ensureEditing()
                    audioEngine.setEQSettingsForInactive(settings, identifier: key)
                },
                onUserPresetSelected: { userPreset in
                    ensureEditing()
                    var current = audioEngine.getEQSettingsForInactive(identifier: key)
                    current.bandGains = userPreset.settings.bandGains
                    audioEngine.setEQSettingsForInactive(current, identifier: key)
                },
                onSavePreset: { name, settings in store.createUserPreset(name: name, settings: settings) },
                onDeleteUserPreset: { store.deleteUserPreset(id: $0) },
                onRenameUserPreset: { store.updateUserPreset(id: $0, name: $1) },
                isEQExpanded: expandedRowID == "\(outputUID):\(displayableApp.id)",
                isParametricEQActive: paramActive,
                onEQToggle: { toggleEQ(for: "\(outputUID):\(displayableApp.id)", scrollProxy: scrollProxy) },
                onOpenParametricEQ: {
                    ensureEditing()
                    MixWindow.show(audioEngine, appKey: key)
                },
                isFocused: false
            )
        }
    }

    /// Edit mode content for apps: simplified rows with eye toggle + hidden section at bottom.
    private let appEditColumns = [
        GridItem(.flexible(), spacing: DesignTokens.Spacing.xs),
        GridItem(.flexible(), spacing: DesignTokens.Spacing.xs)
    ]

    @ViewBuilder
    private var appEditModeContent: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            // Visible apps in 2-column grid
            LazyVGrid(columns: appEditColumns, spacing: DesignTokens.Spacing.xs) {
                ForEach(audioEngine.displayableApps) { displayableApp in
                    switch displayableApp {
                    case .active(let app):
                        AppEditRow(
                            icon: app.icon,
                            name: app.name,
                            isIgnored: false,
                            isPinned: audioEngine.isPinned(app),
                            onToggleVisibility: { audioEngine.ignoreApp(app) },
                            onTogglePin: {
                                if audioEngine.isPinned(app) {
                                    audioEngine.unpinApp(app.persistenceIdentifier)
                                } else {
                                    audioEngine.pinApp(app)
                                }
                            }
                        )
                    case .pinnedInactive(let info):
                        AppEditRow(
                            icon: displayableApp.icon,
                            name: info.displayName,
                            isIgnored: false,
                            isPinned: true,
                            onToggleVisibility: {
                                let hiddenInfo = IgnoredAppInfo(
                                    persistenceIdentifier: info.persistenceIdentifier,
                                    displayName: info.displayName,
                                    bundleID: info.bundleID
                                )
                                audioEngine.settingsManager.ignoreApp(info.persistenceIdentifier, info: hiddenInfo)
                            },
                            onTogglePin: {
                                audioEngine.unpinApp(info.persistenceIdentifier)
                            }
                        )
                    }
                }
            }

            // Ignored apps section
            let ignoredApps = audioEngine.settingsManager.getIgnoredAppInfo()
                .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            if !ignoredApps.isEmpty {
                Divider()
                    .padding(.vertical, DesignTokens.Spacing.xs)

                Text("Ignored")
                    .sectionHeaderStyle()
                    .padding(.bottom, DesignTokens.Spacing.xs)

                LazyVGrid(columns: appEditColumns, spacing: DesignTokens.Spacing.xs) {
                    ForEach(ignoredApps, id: \.persistenceIdentifier) { info in
                        AppEditRow(
                            icon: DisplayableApp.loadIcon(bundleID: info.bundleID),
                            name: info.displayName,
                            isIgnored: true,
                            isPinned: false,
                            onToggleVisibility: { audioEngine.unignoreApp(info.persistenceIdentifier) },
                            onTogglePin: {}
                        )
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func appsContent(scrollProxy: ScrollViewProxy) -> some View {
        let presets = audioEngine.settingsManager.getUserPresets()
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(audioEngine.displayableApps) { displayableApp in
                switch displayableApp {
                case .active(let app):
                    activeAppRow(app: app, displayableApp: displayableApp, userPresets: presets, scrollProxy: scrollProxy)

                case .pinnedInactive(let info):
                    inactiveAppRow(info: info, displayableApp: displayableApp, userPresets: presets, scrollProxy: scrollProxy)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func missingDevicesSummary(_ uids: [String]) -> (short: String, full: String) {
        let names = uids.map { audioEngine.displayName(forDeviceUID: $0) ?? String(localized: "指定した出力") }
        let sep = Locale.current.language.languageCode == "ja" ? "、" : ", "
        let full = names.joined(separator: sep)
        if names.count > 1 {
            return (String(localized: "\(names[0]) ほか\(names.count - 1)台"), full)
        }
        return (names.first ?? String(localized: "指定した出力"), full)
    }

    /// Row for an active app (currently producing audio)
    @ViewBuilder
    private func activeAppRow(app: AudioApp, displayableApp: DisplayableApp, userPresets: [UserEQPreset], scrollProxy: ScrollViewProxy) -> some View {
        if let deviceUID = audioEngine.configuredDeviceUID(for: app) {
            let book = audioEngine.settingsManager.mixBook
            let editing = book.current
            let profile = editing.flatMap { book.selected[$0] }
            let live = audioEngine.liveOutputUIDs(for: app)
            let routed = live.contains(editing ?? "")
            let mode = audioEngine.getDeviceSelectionMode(for: app)
            let selectedUIDs = audioEngine.getSelectedDeviceUIDs(for: app)
            let isWaiting = audioEngine.isSilencedWaitingForOutput(for: app)
            let missingUIDs = audioEngine.missingFixedOutputUIDs(for: app.persistenceIdentifier)
            let canEdit = {
                let current = audioEngine.settingsManager.mixBook
                return editing == current.current && editing.flatMap { current.selected[$0] } == profile
            }
            if isWaiting {
                if mode == .multi && selectedUIDs.isEmpty {
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            LucideIcon(name: .alertTriangle, size: 12)
                            Text("\(app.name)：出力先が未選択のため無音です")
                        }
                            .foregroundStyle(DesignTokens.Colors.warningText)
                            .lineLimit(1)
                        Spacer()
                        Button("既定出力に変更") {
                            audioEngine.setDeviceSelectionMode(for: app, to: .single)
                            audioEngine.setDevice(for: app, deviceUID: nil)
                        }
                        .controlSize(.mini)
                    }
                    .font(.caption)
                    .padding(.top, 4)
                } else if !missingUIDs.isEmpty {
                    let missing = missingDevicesSummary(missingUIDs)
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            LucideIcon(name: .alertTriangle, size: 12)
                            Text("\(app.name)：\(missing.short)（未接続・無音で待機中）")
                        }
                            .foregroundStyle(DesignTokens.Colors.warningText)
                            .lineLimit(1)
                            .help(String(localized: "\(app.name)：\(missing.full)（未接続・無音で待機中）"))
                        Spacer()
                        Button("既定出力に変更") {
                            if mode == .multi {
                                audioEngine.setDeviceSelectionMode(for: app, to: .single)
                            }
                            audioEngine.setDevice(for: app, deviceUID: nil)
                        }
                        .controlSize(.mini)
                    }
                    .font(.caption)
                    .padding(.top, 4)
                } else {
                    HStack(spacing: 6) {
                        Text("\(app.name)：出力を切り替え中…")
                            .lineLimit(1)
                        Spacer()
                        Button("既定出力に変更") {
                            if mode == .multi {
                                audioEngine.setDeviceSelectionMode(for: app, to: .single)
                            }
                            audioEngine.setDevice(for: app, deviceUID: nil)
                        }
                        .controlSize(.mini)
                    }
                    .font(.caption)
                    .foregroundStyle(DesignTokens.Colors.textPrimary.opacity(0.82))
                    .padding(.top, 4)
                }
            } else if !missingUIDs.isEmpty, let activeUID = live.first {
                let missing = missingDevicesSummary(missingUIDs)
                let activeName = audioEngine.displayName(forDeviceUID: activeUID) ?? activeUID
                let isSelectedSubset = mode == .multi && live.contains(where: { selectedUIDs.contains($0) })
                HStack(spacing: 6) {
                    if isSelectedSubset {
                        let text = String(localized: "\(app.name)：一部未接続（\(missing.short)）")
                        let tooltip = String(localized: "\(app.name)：一部未接続（\(missing.full)）")
                        HStack(spacing: 5) {
                            LucideIcon(name: .alertTriangle, size: 12)
                            Text(text)
                        }
                            .foregroundStyle(DesignTokens.Colors.warningText)
                            .lineLimit(1)
                            .help(tooltip)
                    } else {
                        let text = String(localized: "\(app.name)：\(missing.short)未接続→\(activeName)で再生中")
                        let tooltip = String(localized: "\(app.name)：\(missing.full)未接続→\(activeName)で再生中")
                        HStack(spacing: 5) {
                            LucideIcon(name: .gitBranch, size: 12)
                            Text(text)
                        }
                            .foregroundStyle(DesignTokens.Colors.textPrimary.opacity(0.82))
                            .lineLimit(1)
                            .help(tooltip)
                    }
                    Spacer()
                    if !routed {
                        Button("編集") {
                            audioEngine.activateMix(activeUID)
                        }
                        .controlSize(.mini)
                        .help(String(localized: "\(activeName)の設定を編集"))
                    }
                }
                .font(.caption)
                .padding(.top, 4)
            } else if !routed {
                HStack(spacing: 6) {
                    if let first = live.first {
                        let destName = audioEngine.displayName(forDeviceUID: first) ?? first
                        Text("\(app.name)：この設定は現在の出力に反映されません")
                            .lineLimit(1)
                        Spacer()
                        Button {
                            audioEngine.activateMix(first)
                        } label: {
                            Text("\(destName)を編集").lineLimit(1)
                        }
                        .controlSize(.mini)
                        .help("送信先の設定を編集")
                    } else {
                        Text("\(app.name)：出力待ち")
                            .lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(DesignTokens.Colors.textPrimary.opacity(0.82))
                .padding(.top, 4)
            }
            AppRow(
                app: app,
                volume: audioEngine.getVolume(for: app),
                devices: sortedDevices,
                allConnectedDevices: audioEngine.outputDevices,
                deviceIconOverrides: audioEngine.settingsManager.deviceIconOverrides,
                knownDeviceNames: audioEngine.settingsManager.settings.knownDeviceNames,
                selectedDeviceUID: deviceUID,
                selectedDeviceUIDs: audioEngine.getSelectedDeviceUIDs(for: app),
                isFollowingDefault: audioEngine.isConfiguredFollowingDefault(for: app),
                defaultDeviceUID: deviceVolumeMonitor.defaultDeviceUID,
                deviceSelectionMode: audioEngine.getDeviceSelectionMode(for: app),
                isMuted: audioEngine.getMute(for: app),
                boost: audioEngine.getBoost(for: app),
                gainMultiplier: audioEngine.getGainMultiplier(for: app),
                onBoostChange: { boost in
                    guard canEdit() else { return }
                    audioEngine.setBoost(for: app, to: boost)
                },
                onGainMultiplierChange: { mult in
                    guard canEdit() else { return }
                    audioEngine.setGainMultiplier(for: app, to: mult)
                },
                meter: isPopupVisible && routed ? MeterSource(uid: editing ?? "") {
                    audioEngine.takeAppPeaks(pid: app.id, uid: editing ?? "")
                } : nil,
                onVolumeChange: { volume in
                    guard canEdit() else { return }
                    audioEngine.setVolume(for: app, to: volume)
                },
                onMuteChange: { muted in
                    guard canEdit() else { return }
                    audioEngine.setMute(for: app, to: muted)
                },
                onDeviceSelected: { newDeviceUID in
                    audioEngine.setDevice(for: app, deviceUID: newDeviceUID)
                },
                onDevicesSelected: { uids in
                    audioEngine.setSelectedDeviceUIDs(for: app, to: uids)
                },
                onDeviceModeChange: { mode in
                    audioEngine.setDeviceSelectionMode(for: app, to: mode)
                },
                onSelectFollowDefault: {
                    audioEngine.setDevice(for: app, deviceUID: nil)
                },
                onAppActivate: {
                    activateApp(pid: app.id, bundleID: app.bundleID)
                },
                eqSettings: audioEngine.getEQSettings(for: app),
                userPresets: userPresets,
                onEQChange: { settings in
                    guard canEdit() else { return }
                    audioEngine.setEQSettings(settings, for: app)
                },
                onUserPresetSelected: { userPreset in
                    guard canEdit() else { return }
                    // Apply only bandGains — preserve app's current isEnabled state
                    var current = audioEngine.getEQSettings(for: app)
                    current.bandGains = userPreset.settings.bandGains
                    audioEngine.setEQSettings(current, for: app)
                },
                onSavePreset: { name, settings in
                    audioEngine.settingsManager.createUserPreset(name: name, settings: settings)
                },
                onDeleteUserPreset: { id in
                    audioEngine.settingsManager.deleteUserPreset(id: id)
                },
                onRenameUserPreset: { id, newName in
                    audioEngine.settingsManager.updateUserPreset(id: id, name: newName)
                },
                isEQExpanded: expandedRowID == displayableApp.id,
                isParametricEQActive: audioEngine.isParametricEQActive(for: app.persistenceIdentifier),
                onEQToggle: {
                    toggleEQ(for: displayableApp.id, scrollProxy: scrollProxy)
                },
                onOpenParametricEQ: { MixWindow.show(audioEngine, appKey: app.persistenceIdentifier) },
                isFocused: hasKeyboardEngaged && selectedRow == .app(persistenceID: displayableApp.id)
            )
            .id(PopupKeyboardNavModel.RowID.app(persistenceID: displayableApp.id))
        }
    }

    /// Row for a pinned inactive app (not currently producing audio)
    @ViewBuilder
    private func inactiveAppRow(info: PinnedAppInfo, displayableApp: DisplayableApp, userPresets: [UserEQPreset], scrollProxy: ScrollViewProxy) -> some View {
        let identifier = info.persistenceIdentifier
        let book = audioEngine.settingsManager.mixBook
        let uid = book.current
        let id = uid.flatMap { book.selected[$0] }
        let selectedUID = audioEngine.getDeviceRoutingForInactive(identifier: identifier)
        let selectedUIDs = audioEngine.getSelectedDeviceUIDsForInactive(identifier: identifier)
        let followsDefault = audioEngine.isFollowingDefaultForInactive(identifier: identifier)
        let mode = audioEngine.getDeviceSelectionModeForInactive(identifier: identifier)
        let configuredUIDs: [String] = {
            switch mode {
            case .single:
                let target = followsDefault ? deviceVolumeMonitor.defaultDeviceUID : selectedUID
                return target.map { [$0] } ?? []
            case .multi:
                return selectedUIDs.sorted()
            }
        }()
        let connectedTargetUIDs = configuredUIDs.filter { target in
            audioEngine.outputDevices.contains { $0.uid == target }
        }
        let missingUIDs = audioEngine.missingFixedOutputUIDs(for: identifier)
        let canEdit = {
            let current = audioEngine.settingsManager.mixBook
            return uid == current.current && id == uid.flatMap { current.selected[$0] }
        }
        if !missingUIDs.isEmpty && connectedTargetUIDs.isEmpty {
            let missing = missingDevicesSummary(missingUIDs)
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    LucideIcon(name: .alertTriangle, size: 12)
                    Text("\(info.displayName)：\(missing.short)（未接続）")
                }
                    .foregroundStyle(DesignTokens.Colors.warningText)
                    .lineLimit(1)
                    .help(String(localized: "\(info.displayName)：\(missing.full)（未接続）"))
                Spacer()
                Button("既定出力に変更") {
                    if mode == .multi {
                        audioEngine.setDeviceSelectionModeForInactive(identifier: identifier, to: .single)
                    }
                    audioEngine.setDeviceRoutingForInactive(identifier: identifier, deviceUID: nil)
                }
                .controlSize(.mini)
            }
            .font(.caption)
            .padding(.top, 4)
        } else if let editing = uid, !connectedTargetUIDs.isEmpty, !connectedTargetUIDs.contains(editing),
                  let first = connectedTargetUIDs.first {
            let destName = audioEngine.displayName(forDeviceUID: first) ?? first
            HStack(spacing: 6) {
                Text("\(info.displayName)：この設定は現在の出力に反映されません")
                    .lineLimit(1)
                Spacer()
                Button {
                    audioEngine.activateMix(first)
                } label: {
                    Text("\(destName)を編集").lineLimit(1)
                }
                .controlSize(.mini)
                .help("送信先の設定を編集")
            }
            .font(.caption)
            .foregroundStyle(DesignTokens.Colors.textPrimary.opacity(0.82))
            .padding(.top, 4)
        }
        InactiveAppRow(
            appInfo: info,
            icon: displayableApp.icon,
            volume: audioEngine.getVolumeForInactive(identifier: identifier),
            devices: sortedDevices,
            allConnectedDevices: audioEngine.outputDevices,
            deviceIconOverrides: audioEngine.settingsManager.deviceIconOverrides,
            knownDeviceNames: audioEngine.settingsManager.settings.knownDeviceNames,
            selectedDeviceUID: selectedUID,
            selectedDeviceUIDs: selectedUIDs,
            isFollowingDefault: followsDefault,
            defaultDeviceUID: deviceVolumeMonitor.defaultDeviceUID,
            deviceSelectionMode: mode,
            isMuted: audioEngine.getMuteForInactive(identifier: identifier),
            boost: audioEngine.getBoostForInactive(identifier: identifier),
            gainMultiplier: audioEngine.getGainMultiplierForInactive(identifier: identifier),
            onBoostChange: { boost in
                guard canEdit() else { return }
                audioEngine.setBoostForInactive(identifier: identifier, to: boost)
            },
            onGainMultiplierChange: { mult in
                guard canEdit() else { return }
                audioEngine.setGainMultiplierForInactive(identifier: identifier, to: mult)
            },
            onVolumeChange: { volume in
                guard canEdit() else { return }
                audioEngine.setVolumeForInactive(identifier: identifier, to: volume)
            },
            onMuteChange: { muted in
                guard canEdit() else { return }
                audioEngine.setMuteForInactive(identifier: identifier, to: muted)
            },
            onDeviceSelected: { newDeviceUID in
                audioEngine.setDeviceRoutingForInactive(identifier: identifier, deviceUID: newDeviceUID)
            },
            onDevicesSelected: { uids in
                audioEngine.setSelectedDeviceUIDsForInactive(identifier: identifier, to: uids)
            },
            onDeviceModeChange: { mode in
                audioEngine.setDeviceSelectionModeForInactive(identifier: identifier, to: mode)
            },
            onSelectFollowDefault: {
                audioEngine.setDeviceRoutingForInactive(identifier: identifier, deviceUID: nil)
            },
            eqSettings: audioEngine.getEQSettingsForInactive(identifier: identifier),
            userPresets: userPresets,
            onEQChange: { settings in
                guard canEdit() else { return }
                audioEngine.setEQSettingsForInactive(settings, identifier: identifier)
            },
            onUserPresetSelected: { userPreset in
                guard canEdit() else { return }
                // Apply only bandGains — preserve app's current isEnabled state
                var current = audioEngine.getEQSettingsForInactive(identifier: identifier)
                current.bandGains = userPreset.settings.bandGains
                audioEngine.setEQSettingsForInactive(current, identifier: identifier)
            },
            onSavePreset: { name, settings in
                audioEngine.settingsManager.createUserPreset(name: name, settings: settings)
            },
            onDeleteUserPreset: { id in
                audioEngine.settingsManager.deleteUserPreset(id: id)
            },
            onRenameUserPreset: { id, newName in
                audioEngine.settingsManager.updateUserPreset(id: id, name: newName)
            },
            isEQExpanded: expandedRowID == displayableApp.id,
            isParametricEQActive: audioEngine.isParametricEQActive(for: identifier),
            onEQToggle: {
                toggleEQ(for: displayableApp.id, scrollProxy: scrollProxy)
            },
            onOpenParametricEQ: { MixWindow.show(audioEngine, appKey: info.persistenceIdentifier) },
            isFocused: hasKeyboardEngaged && selectedRow == .app(persistenceID: displayableApp.id)
        )
        .id(PopupKeyboardNavModel.RowID.app(persistenceID: displayableApp.id))
    }

    /// Toggle EQ panel for an app (shared between active and inactive rows)
    private func toggleEQ(for appID: String, scrollProxy: ScrollViewProxy) {
        guard !isEQAnimating else { return }
        isEQAnimating = true

        let isExpanding = expandedRowID != appID
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            if expandedRowID == appID {
                expandedRowID = nil
            } else {
                expandedRowID = appID
            }
            if isExpanding {
                scrollProxy.scrollTo(PopupKeyboardNavModel.RowID.app(persistenceID: appID), anchor: .top)
            }
        }

        Task {
            try? await Task.sleep(for: .seconds(0.4))
            isEQAnimating = false
        }
    }

    // MARK: - Device Priority Edit

    private func toggleDevicePriorityEdit() {
        if !showDevices {
            isEditingDevicePriority.toggle()
            editingDevices = false
            return
        }
        if isEditingDevicePriority {
            // Exiting edit mode: persist to the correct priority list and
            // collapse any expanded device detail (the inline body only lives
            // inside edit mode, so it must collapse when the mode does).
            persistEditableOrder()
            isEditingDevicePriority = false
            expandedDeviceUID = nil
            if wasEditingInputDevices {
                updateSortedInputDevices()
            } else {
                updateSortedDevices()
            }
        } else {
            // Entering edit mode: use the full (unfiltered) device list so hidden devices are also shown.
            editingDevices = true
            wasEditingInputDevices = showingInputDevices
            editableDeviceOrder = showingInputDevices
                ? audioEngine.prioritySortedInputDevices
                : audioEngine.prioritySortedOutputDevices
            isEditingDevicePriority = true
        }
    }

    /// Persists the editable order to the correct priority list, preserving disconnected device positions.
    private func persistEditableOrder() {
        guard editingDevices else { return }
        let connectedOrder = editableDeviceOrder.map(\.uid)
        if wasEditingInputDevices {
            audioEngine.settingsManager.mergeInputDevicePriorityOrder(
                oldPriority: audioEngine.settingsManager.inputDevicePriorityOrder,
                connectedOrder: connectedOrder
            )
        } else {
            audioEngine.settingsManager.mergeDevicePriorityOrder(
                oldPriority: audioEngine.settingsManager.devicePriorityOrder,
                connectedOrder: connectedOrder
            )
        }
    }

    /// Exits edit mode, saving the current order. Called on edge cases like device changes.
    private func exitEditModeSaving() {
        guard isEditingDevicePriority else { return }
        persistEditableOrder()
        isEditingDevicePriority = false
        expandedDeviceUID = nil
    }

    /// Merges device list changes into `editableDeviceOrder` while preserving the user's reordering.
    /// Existing devices are refreshed (CoreAudio may reassign AudioDeviceIDs), removed devices are
    /// dropped, and reconnecting devices are inserted at their saved priority position.
    private func mergeDeviceChanges(from latest: [AudioDevice]) {
        let latestByUID = Dictionary(latest.map { ($0.uid, $0) }, uniquingKeysWith: { _, new in new })
        let priorityOrder = wasEditingInputDevices
            ? audioEngine.settingsManager.inputDevicePriorityOrder
            : audioEngine.settingsManager.devicePriorityOrder

        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            // Remove devices that disappeared
            editableDeviceOrder.removeAll { latestByUID[$0.uid] == nil }

            // Refresh existing devices in case AudioDeviceID changed
            for i in editableDeviceOrder.indices {
                if let updated = latestByUID[editableDeviceOrder[i].uid] {
                    editableDeviceOrder[i] = updated
                }
            }

            // Insert reconnecting devices at their saved priority position
            let existingUIDs = Set(editableDeviceOrder.map(\.uid))
            let newDevices = latest.filter { !existingUIDs.contains($0.uid) }
            for device in newDevices {
                let index = Self.priorityInsertionIndex(
                    for: device.uid,
                    in: editableDeviceOrder.map(\.uid),
                    priorityOrder: priorityOrder
                )
                editableDeviceOrder.insert(device, at: index)
            }
        }
    }

    /// Finds the best insertion index for a reconnecting device based on saved priority order.
    ///
    /// Walks `priorityOrder` to find the UIDs that come before and after `uid`, then
    /// places the device between them in `currentOrder`. Falls back to appending at the end
    /// if the device isn't in the priority list or no neighbors are present.
    ///
    /// - Parameters:
    ///   - uid: The device UID to insert.
    ///   - currentOrder: The current list of device UIDs.
    ///   - priorityOrder: The saved full priority list.
    /// - Returns: The index at which to insert the device.
    static func priorityInsertionIndex(for uid: String, in currentOrder: [String], priorityOrder: [String]) -> Int {
        guard let priorityIndex = priorityOrder.firstIndex(of: uid) else {
            // Brand new device not in priority list — append at end
            return currentOrder.count
        }

        // Find the closest priority neighbor that exists in currentOrder and comes AFTER uid in priority.
        // Insert before that neighbor so uid takes its correct position.
        for i in (priorityIndex + 1)..<priorityOrder.count {
            let successor = priorityOrder[i]
            if let currentIndex = currentOrder.firstIndex(of: successor) {
                return currentIndex
            }
        }

        // No successor found — insert at end
        return currentOrder.count
    }

    // MARK: - Helpers

    /// Recomputes sorted output devices, filtering hidden ones.
    /// The current default output device is always kept visible even if hidden.
    /// Falls back to the unfiltered list if the filter produces an empty
    /// result — `defaultDeviceUID` can be briefly nil during device switchover
    /// and we don't want the main view to show zero rows in that window.
    private func updateSortedDevices() {
        let all = audioEngine.prioritySortedOutputDevices
        let defaultUID = deviceVolumeMonitor.defaultDeviceUID
        let filtered = all.filter { device in
            device.uid == defaultUID || !audioEngine.settingsManager.isOutputDeviceHidden(device.uid)
        }
        sortedDevices = filtered.isEmpty ? all : filtered
    }

    /// Recomputes sorted input devices, filtering hidden ones.
    /// The current default input device is always kept visible even if hidden.
    /// Empty-filter fallback mirrors `updateSortedDevices`.
    private func updateSortedInputDevices() {
        let all = audioEngine.prioritySortedInputDevices
        let defaultUID = deviceVolumeMonitor.defaultInputDeviceUID
        let filtered = all.filter { device in
            device.uid == defaultUID || !audioEngine.settingsManager.isInputDeviceHidden(device.uid)
        }
        sortedInputDevices = filtered.isEmpty ? all : filtered
    }

    /// Opens a file panel to import a ParametricEQ.txt for a device
    private func importAutoEQFile(for deviceUID: String) {
        // Dismiss the main popup so the file picker isn't obscured
        NSApp.keyWindow?.resignKey()

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Select an AutoEQ ParametricEQ.txt file"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            let name = url.deletingPathExtension().lastPathComponent
            Task { @MainActor in
                if let profile = audioEngine.autoEQProfileManager.importProfile(from: url, name: name) {
                    audioEngine.setAutoEQProfile(for: deviceUID, profileID: profile.id)
                    autoEQImportError = nil
                } else {
                    autoEQImportError = "Could not read profile — check file format"
                    importErrorClearTask?.cancel()
                    importErrorClearTask = Task {
                        try? await Task.sleep(for: .seconds(3))
                        guard !Task.isCancelled else { return }
                        withAnimation { autoEQImportError = nil }
                    }
                }
            }
        }
    }

    // MARK: - Keyboard Navigation

    private func syncNavOrder() {
        let activeDevices = showingInputDevices ? sortedInputDevices : sortedDevices
        navModel.syncOrder(
            activeDevices: showDevices ? activeDevices : [],
            appPersistenceIDs: !showDevices && permission.status == .authorized ? audioEngine.displayableApps.map(\.id) : [],
            isEditingPriority: isEditingDevicePriority
        )
    }

    private func currentDefaultDeviceUID() -> String? {
        showingInputDevices
            ? deviceVolumeMonitor.defaultInputDeviceUID
            : deviceVolumeMonitor.defaultDeviceUID
    }

    private func handleKeyPress(_ keyPress: KeyPress) -> KeyPress.Result {
        // `.onKeyPress` also fires for focused descendants; yield while a TextField is editing so its Return commits via onSubmit instead of activating a row.
        if NSApp.keyWindow?.firstResponder is NSTextView { return .ignored }
        // Keyboard entry mode: the popup owns every key so the anchor keeps first responder.
        if textEntry.buffer != nil {
            return handleKeyboardEditKey(keyPress)
        }
        let mods = keyPress.modifiers
        let isM = keyPress.key == KeyEquivalent("m")
        let editSeed = digitSeed(for: keyPress)
        let isRecognized: Bool = {
            switch keyPress.key {
            case .upArrow, .downArrow, .leftArrow, .rightArrow, .return, .space, .tab:
                return true
            default:
                return isM || editSeed != nil
            }
        }()
        // Wake gate: compute target locally so first-press actions never read a
        // stale selection. ↑/↓ wake without moving; action keys wake and act on
        // the default in the same press.
        let target: PopupKeyboardNavModel.RowID?
        let wokeUp: Bool
        if !hasKeyboardEngaged && isRecognized {
            hasKeyboardEngaged = true
            target = navModel.defaultFocus(defaultOutputUID: currentDefaultDeviceUID())
            selectedRow = target
            wokeUp = true
        } else {
            target = selectedRow
            wokeUp = false
        }
        switch keyPress.key {
        case .upArrow:
            if wokeUp { return target == nil ? .ignored : .handled }
            if let next = navModel.previous(before: target) {
                selectedRow = next
                return .handled
            }
            return .ignored
        case .downArrow:
            if wokeUp { return target == nil ? .ignored : .handled }
            if let next = navModel.next(after: target) {
                selectedRow = next
                return .handled
            }
            return .ignored
        case .leftArrow:
            return adjustVolume(at: target, direction: -1, shift: mods.contains(.shift))
        case .rightArrow:
            return adjustVolume(at: target, direction: +1, shift: mods.contains(.shift))
        case .return, .space:
            return activate(target)
        case .tab:
            guard case .device = target else { return .ignored }
            toggleDeviceTab()
            return .handled
        default:
            if let editSeed, keyPress.phase == .down, target != nil {
                textEntry.buffer = editSeed
                return .handled
            }
            return isM ? toggleMute(for: target) : .ignored
        }
    }

    /// Consumes every key while entry is active so editing keystrokes never leak to navigation.
    private func handleKeyboardEditKey(_ keyPress: KeyPress) -> KeyPress.Result {
        // The Mac ⌫ key arrives as DEL (U+007F), which `KeyEquivalent.delete` doesn't match.
        if keyPress.characters == "\u{7f}" || keyPress.key == .delete {
            let next = String((textEntry.buffer ?? "").dropLast())
            textEntry.buffer = next.isEmpty ? nil : next
            return .handled
        }
        switch keyPress.key {
        case .return:
            textEntry.commitNonce += 1
            return .handled
        case .escape:
            textEntry.buffer = nil
            return .handled
        default:
            if let digit = digitSeed(for: keyPress), keyPress.phase == .down {
                let current = textEntry.buffer ?? ""
                if current.count < 4 {
                    textEntry.buffer = current + digit
                }
            }
            return .handled
        }
    }

    /// The bare digit `0`–`9` for this key press, or nil (modifier combos excluded).
    private func digitSeed(for keyPress: KeyPress) -> String? {
        guard keyPress.modifiers.intersection([.command, .control, .option]).isEmpty,
              keyPress.characters.count == 1,
              let ch = keyPress.characters.first,
              ("0"..."9").contains(ch)
        else { return nil }
        return String(ch)
    }

    private func adjustVolume(at target: PopupKeyboardNavModel.RowID?, direction: Int, shift: Bool) -> KeyPress.Result {
        guard let target else { return .ignored }
        let baseStep = audioEngine.settingsManager.appSettings.volumeHotkeyStep.sliderDelta
        let step = shift ? baseStep * 2.0 : baseStep
        let delta = step * Double(direction)
        switch target {
        case .app(let persistenceID):
            if let app = audioEngine.apps.first(where: { $0.persistenceIdentifier == persistenceID }) {
                applyAppVolumeStep(
                    currentGain: audioEngine.currentVolume(for: app),
                    currentMute: audioEngine.isMuted(for: app),
                    direction: direction,
                    delta: delta,
                    setGain: { audioEngine.setVolume(for: app, to: $0) },
                    setMute: { audioEngine.setMute(for: app, to: $0) }
                )
                return .handled
            }
            applyAppVolumeStep(
                currentGain: audioEngine.getVolumeForInactive(identifier: persistenceID),
                currentMute: audioEngine.getMuteForInactive(identifier: persistenceID),
                direction: direction,
                delta: delta,
                setGain: { audioEngine.setVolumeForInactive(identifier: persistenceID, to: $0) },
                setMute: { audioEngine.setMuteForInactive(identifier: persistenceID, to: $0) }
            )
            return .handled
        case .device(let uid):
            if showingInputDevices {
                guard let device = sortedInputDevices.first(where: { $0.uid == uid }) else {
                    return .ignored
                }
                let current = Double(deviceVolumeMonitor.inputVolumes[device.id] ?? 1.0)
                let next = Float(max(0.0, min(1.0, current + delta)))
                deviceVolumeMonitor.setInputVolume(for: device.id, to: next)
            } else {
                guard let device = sortedDevices.first(where: { $0.uid == uid }) else {
                    return .ignored
                }
                let tier = audioEngine.outputVolumeBackend(for: device.id)
                let currentGain = deviceVolumeMonitor.volumes[device.id] ?? 1.0
                let currentMute = deviceVolumeMonitor.muteStates[device.id] ?? false
                let currentSlider = VolumeMapping.sliderFraction(forSystemGain: currentGain, tier: tier)
                let nextSlider = max(0.0, min(1.0, currentSlider + delta))
                DeviceRow.applySliderChange(
                    nextSlider,
                    backend: tier,
                    isMuted: currentMute,
                    onVolumeChange: { deviceVolumeMonitor.setVolume(for: device.id, to: $0) },
                    onMuteToggle: { deviceVolumeMonitor.setMute(for: device.id, to: false) }
                )
            }
            return .handled
        }
    }

    /// Mirrors `ShortcutsRegistry.adjustTargetVolume`'s mute-edge semantics for
    /// both active and pinned-inactive app rows.
    private func applyAppVolumeStep(
        currentGain: Float,
        currentMute: Bool,
        direction: Int,
        delta: Double,
        setGain: (Float) -> Void,
        setMute: (Bool) -> Void
    ) {
        let currentSlider = VolumeMapping.gainToSlider(currentGain)
        let nextSlider = max(0.0, min(1.0, currentSlider + delta))
        let nextGain = VolumeMapping.sliderToGain(nextSlider)
        let willBeSilent = nextSlider <= 0.001
        if direction > 0 {
            if currentMute { setMute(false) }
        } else if currentMute && !willBeSilent {
            setMute(false)
        } else if !currentMute && willBeSilent {
            setMute(true)
        }
        setGain(nextGain)
    }

    private func toggleMute(for target: PopupKeyboardNavModel.RowID?) -> KeyPress.Result {
        guard let target else { return .ignored }
        switch target {
        case .app(let persistenceID):
            if let app = audioEngine.apps.first(where: { $0.persistenceIdentifier == persistenceID }) {
                audioEngine.toggleMute(for: app)
                return .handled
            }
            let current = audioEngine.getMuteForInactive(identifier: persistenceID)
            audioEngine.setMuteForInactive(identifier: persistenceID, to: !current)
            return .handled
        case .device(let uid):
            if showingInputDevices {
                guard let device = sortedInputDevices.first(where: { $0.uid == uid }) else {
                    return .ignored
                }
                let current = deviceVolumeMonitor.inputMuteStates[device.id] ?? false
                deviceVolumeMonitor.setInputMute(for: device.id, to: !current)
            } else {
                guard let device = sortedDevices.first(where: { $0.uid == uid }) else {
                    return .ignored
                }
                let current = deviceVolumeMonitor.muteStates[device.id] ?? false
                deviceVolumeMonitor.setMute(for: device.id, to: !current)
            }
            return .handled
        }
    }

    private func activate(_ target: PopupKeyboardNavModel.RowID?) -> KeyPress.Result {
        guard let target else { return .ignored }
        switch target {
        case .device(let uid):
            if showingInputDevices {
                guard let device = sortedInputDevices.first(where: { $0.uid == uid }) else {
                    return .ignored
                }
                audioEngine.setLockedInputDevice(device)
            } else {
                guard let device = sortedDevices.first(where: { $0.uid == uid }) else {
                    return .ignored
                }
                audioEngine.setDefaultOutputDevice(device.id)
            }
            NSApp.keyWindow?.resignKey()
            return .handled
        case .app(let persistenceID):
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                expandedRowID = (expandedRowID == persistenceID) ? nil : persistenceID
            }
            return .handled
        }
    }

    private func toggleDeviceTab() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
            showingInputDevices.toggle()
        }
    }

    /// Activates an app, bringing it to foreground and restoring minimized windows
    private func activateApp(pid: pid_t, bundleID: String?) {
        // Step 1: Always activate via NSRunningApplication (reliable for non-minimized)
        let runningApp = NSWorkspace.shared.runningApplications.first { $0.processIdentifier == pid }
        runningApp?.activate()

        // Step 2: Try to restore minimized windows via AppleScript
        if let bundleID = bundleID {
            // reopen + activate restores minimized windows for most apps
            let script = NSAppleScript(source: """
                tell application id "\(bundleID)"
                    reopen
                    activate
                end tell
                """)
            script?.executeAndReturnError(nil)
        }
    }
}

// MARK: - Previews

#Preview("Menu Bar Popup") {
    // Note: This preview requires mock AudioEngine and DeviceVolumeMonitor
    // For now, just show the structure
    PreviewContainer {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            SectionHeader(title: "Output Devices")
                .padding(.bottom, DesignTokens.Spacing.xs)

            ForEach(MockData.sampleDevices.prefix(2)) { device in
                DeviceRow(
                    device: device,
                    isDefault: device == MockData.sampleDevices[0],
                    volume: 0.75,
                    isMuted: false,
                    onSetDefault: {},
                    onVolumeChange: { _ in },
                    onMuteToggle: {}
                )
            }

            Divider()
                .padding(.vertical, DesignTokens.Spacing.xs)

            SectionHeader(title: "Apps")
                .padding(.bottom, DesignTokens.Spacing.xs)

            ForEach(MockData.sampleApps.prefix(3)) { app in
                AppRow(
                    app: app,
                    volume: Float.random(in: 0.5...1.5),
                    devices: MockData.sampleDevices,
                    selectedDeviceUID: MockData.sampleDevices[0].uid,
                    isMuted: false,
                    onVolumeChange: { _ in },
                    onMuteChange: { _ in },
                    onDeviceSelected: { _ in }
                )
            }

            Divider()
                .padding(.vertical, DesignTokens.Spacing.xs)

            Button {} label: {
                HStack(spacing: 6) {
                    Text("Quit")
                    Text("⌘Q")
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .font(DesignTokens.Typography.caption)
        }
    }
}
