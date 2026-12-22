import AppKit
import Foundation

/// Lightweight GitHub Releases update checker & asset downloader for `tomakura/Wolmix`.
@Observable
@MainActor
final class UpdateChecker {
    static let shared = UpdateChecker()

    struct ReleaseInfo: Equatable, Sendable {
        let version: String
        let tagName: String
        let notes: String
        let htmlURL: URL
        let downloadURL: URL?
        let assetName: String?
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate(current: String)
        case available(ReleaseInfo)
        case downloading(progress: String)
        case downloaded(URL)
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date?
    private let latestEndpoint = URL(string: "https://api.github.com/repos/tomakura/Wolmix/releases/latest")!
    private static let lastCheckKey = "Wolmix.lastUpdateCheck"

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    init() {
        if let ts = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date {
            lastChecked = ts
        }
    }

    /// Automatic check called on launch when enabled in settings (throttled to 12 hours).
    func checkAutomaticallyIfNeeded(enabled: Bool) {
        guard enabled else { return }
        if let lastChecked, Date().timeIntervalSince(lastChecked) < 12 * 3600 { return }
        Task { await checkNow(silentErrors: true) }
    }

    func checkNow(silentErrors: Bool = false) async {
        guard state != .checking else { return }
        state = .checking
        var req = URLRequest(url: latestEndpoint)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Wolmix/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 12

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                if silentErrors {
                    state = .idle
                } else if code == 404 {
                    state = .failed(String(localized: "公開済みのリリースが見つかりませんでした。"))
                } else {
                    state = .failed(String(localized: "アップデートの確認に失敗しました（HTTP \(code)）。"))
                }
                return
            }

            let decoded = try JSONDecoder().decode(GitHubRelease.self, from: data)
            let normalized = decoded.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            let now = Date()
            lastChecked = now
            UserDefaults.standard.set(now, forKey: Self.lastCheckKey)

            if Self.isNewer(normalized, than: currentVersion) {
                let asset = decoded.assets.first {
                    let lower = $0.name.lowercased()
                    return lower.hasSuffix(".zip") || lower.hasSuffix(".dmg")
                }
                let info = ReleaseInfo(
                    version: normalized,
                    tagName: decoded.tagName,
                    notes: decoded.body ?? "",
                    htmlURL: URL(string: decoded.htmlURL) ?? URL(string: "https://github.com/tomakura/Wolmix/releases")!,
                    downloadURL: asset.flatMap { URL(string: $0.browserDownloadURL) },
                    assetName: asset?.name
                )
                state = .available(info)
            } else {
                state = .upToDate(current: currentVersion)
            }
        } catch {
            state = silentErrors ? .idle : .failed(String(localized: "アップデートの確認に失敗しました：\(error.localizedDescription)"))
        }
    }

    func downloadAndReveal(_ release: ReleaseInfo) async {
        guard let url = release.downloadURL else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }
        state = .downloading(progress: release.assetName ?? release.version)
        do {
            let (tempURL, response) = try await URLSession.shared.download(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                state = .failed(String(localized: "ダウンロードに失敗しました（HTTP \(code)）。"))
                return
            }
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let filename = release.assetName ?? "Wolmix-\(release.version).zip"
            let destination = downloads.appendingPathComponent(filename)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: tempURL, to: destination)
            state = .downloaded(destination)
            NSWorkspace.shared.activateFileViewerSelecting([destination])
        } catch {
            state = .failed(String(localized: "ダウンロードに失敗しました：\(error.localizedDescription)"))
        }
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                .split(separator: "-")
                .first?
                .split(separator: ".")
                .map { Int($0) ?? 0 } ?? [0]
        }
        let a = parts(candidate)
        let b = parts(current)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }

    private struct GitHubRelease: Decodable {
        let tagName: String
        let htmlURL: String
        let body: String?
        let assets: [Asset]

        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: String
            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case body
            case assets
        }
    }
}
