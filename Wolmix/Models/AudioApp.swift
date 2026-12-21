// Wolmix/Models/AudioApp.swift
import AppKit
import AudioToolbox

struct AudioApp: Identifiable, Hashable {
    let id: pid_t
    let processObjectIDs: [AudioObjectID]
    let name: String
    let icon: NSImage
    let bundleID: String?
    let isHelperBacked: Bool
    let persistenceIdentifier: String

    init(
        id: pid_t,
        processObjectIDs: [AudioObjectID],
        name: String,
        icon: NSImage,
        bundleID: String?,
        isHelperBacked: Bool = false,
        executableURL: URL? = nil
    ) {
        self.id = id
        self.processObjectIDs = processObjectIDs
        self.name = name
        self.icon = icon
        self.bundleID = bundleID
        self.isHelperBacked = isHelperBacked
        if let bundleID, !bundleID.isEmpty {
            persistenceIdentifier = bundleID
        } else if let url = executableURL, url.isFileURL {
            persistenceIdentifier = "executable:" + url.resolvingSymlinksInPath().path
        } else {
            // Process objects only identify this live session. Never serialize them.
            persistenceIdentifier = "session:\(id):\(processObjectIDs.first ?? 0)"
        }
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: AudioApp, rhs: AudioApp) -> Bool {
        lhs.id == rhs.id
    }
}
