import AppKit
import Foundation
import Observation

/// Checks GitHub Releases (`duck28/vigil-for-mac`) for newer stable versions.
@MainActor @Observable
final class UpdateChecker {
    struct Update: Equatable {
        let version: String
        let releasePageURL: URL
        let downloadURL: URL
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Update)
        case failed(String)
    }

    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/duck28/vigil-for-mac/releases/latest")!
    private static let interval: TimeInterval = 12 * 60 * 60

    private(set) var state: State = .idle
    @ObservationIgnored private var scheduled: Task<Void, Never>?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    var availableUpdate: Update? {
        if case .available(let update) = state { return update }
        return nil
    }

    func startAutomaticChecks(enabled: Bool) {
        scheduled?.cancel()
        scheduled = nil
        guard enabled else { return }
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5)) // keep launch instant
            while let self, !Task.isCancelled {
                await self.check(userInitiated: false)
                try? await Task.sleep(for: .seconds(Self.interval))
            }
        }
    }

    func check(userInitiated: Bool) async {
        if state == .checking { return }
        if userInitiated { state = .checking }

        var request = URLRequest(url: Self.latestReleaseAPI)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Vigil/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                if userInitiated { state = .failed("Couldn't reach GitHub Releases.") }
                return
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            guard !release.draft, !release.prerelease, let page = URL(string: release.html_url) else {
                if userInitiated { state = .upToDate }
                return
            }
            let remote = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            if Self.isVersion(remote, newerThan: currentVersion) {
                let dmg = release.assets.first { $0.name.lowercased().hasSuffix(".dmg") }
                state = .available(Update(version: remote, releasePageURL: page,
                                          downloadURL: dmg.flatMap { URL(string: $0.browser_download_url) } ?? page))
            } else {
                state = .upToDate
            }
        } catch {
            if userInitiated { state = .failed("Update check failed: \(error.localizedDescription)") }
        }
    }

    /// Numeric, component-wise comparison of dotted versions ("1.10.0" > "1.9.2").
    static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private struct Release: Decodable {
        let tag_name: String
        let html_url: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
    }
}
