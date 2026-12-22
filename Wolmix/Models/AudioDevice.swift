// Wolmix/Models/AudioDevice.swift
import AppKit
import AudioToolbox

struct AudioDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let icon: NSImage?
    let supportsAutoEQ: Bool

    /// Returns true when this device represents Mac built-in speakers (not plugged-in headphones).
    var isMacBuiltInSpeaker: Bool {
        if id != 0 && id.readTransportType() == .builtIn {
            return !id.builtInHasHeadphonesActive()
        }
        let lowerUID = uid.lowercased()
        if lowerUID.contains("builtinspeaker") { return true }
        let lowerName = name.lowercased()
        let isMacName = lowerName.contains("macbook")
            || lowerName.contains("imac")
            || lowerName.contains("mac studio")
            || lowerName.contains("mac mini")
        let isSpeakerName = lowerName.contains("speaker") || name.contains("スピーカー")
        return isMacName && isSpeakerName && !supportsAutoEQ
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(uid)
    }

    static func == (lhs: AudioDevice, rhs: AudioDevice) -> Bool {
        lhs.uid == rhs.uid
    }
}
