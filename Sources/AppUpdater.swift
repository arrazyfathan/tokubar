import AppKit
import CryptoKit
import Foundation

struct ReleaseInfo: Equatable {
    let tagName: String
    let version: String
    let htmlURL: URL
    let dmgURL: URL
    let dmgFileName: String
    let sha256URL: URL?
    let notes: String
}

enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case available(ReleaseInfo)
    case downloading(ReleaseInfo, progress: Double)
    case verifying(ReleaseInfo)
    case installing(ReleaseInfo)
    case failed(String)
}

/// Zero-dependency GitHub Releases checker and self-updating DMG installer for TokuBar.
/// Uses GitHub's public Releases API, verifies SHA-256 via CryptoKit, mounts the DMG,
/// verifies code signature, swaps the .app bundle safely, and relaunches.
final class AppUpdater: NSObject, URLSessionDownloadDelegate {
    static let shared = AppUpdater()

    static let repoOwner = "arrazyfathan"
    static let repoName = "tokubar"

    var onStateChanged: ((UpdateState) -> Void)?
    private(set) var state: UpdateState = .idle {
        didSet {
            let current = state
            DispatchQueue.main.async { [weak self] in
                self?.onStateChanged?(current)
            }
        }
    }

    private var downloadSession: URLSession?
    private var activeDownloadTask: URLSessionDownloadTask?
    private var activeRelease: ReleaseInfo?
    private var downloadTempDir: URL?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    static func compareSemver(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = parseSemver(lhs)
        let b = parseSemver(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va < vb { return .orderedAscending }
            if va > vb { return .orderedDescending }
        }
        return .orderedSame
    }

    private static func parseSemver(_ raw: String) -> [Int] {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        if let dash = s.firstIndex(of: "-") {
            s = String(s[..<dash])
        }
        return s.split(separator: ".").map { Int($0) ?? 0 }
    }

    // MARK: - Check Latest Release

    func checkForUpdates(silent: Bool = false) {
        if case .checking = state { return }
        if case .downloading = state { return }
        if case .verifying = state { return }
        if case .installing = state { return }

        if !silent {
            state = .checking
        }

        let apiURL = URL(string: "https://api.github.com/repos/\(Self.repoOwner)/\(Self.repoName)/releases/latest")!
        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("TokuBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 12

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else { return }

            if let error = error {
                if !silent {
                    self.state = .failed("Network error: \(error.localizedDescription)")
                }
                return
            }

            guard let http = response as? HTTPURLResponse else {
                if !silent { self.state = .failed("Invalid server response.") }
                return
            }

            guard http.statusCode == 200, let data = data else {
                if !silent {
                    if http.statusCode == 404 {
                        self.state = .failed("No published releases found.")
                    } else if http.statusCode == 403 {
                        self.state = .failed("GitHub API rate limit reached. Try again shortly.")
                    } else {
                        self.state = .failed("Update check failed (HTTP \(http.statusCode)).")
                    }
                }
                return
            }

            guard let release = Self.parseReleaseJSON(data: data) else {
                if !silent { self.state = .failed("No macOS DMG asset found in latest release.") }
                return
            }

            if Self.compareSemver(release.version, self.currentVersion) == .orderedDescending {
                self.state = .available(release)
            } else if !silent {
                self.state = .upToDate(currentVersion: self.currentVersion)
            }
        }.resume()
    }

    static func parseReleaseJSON(data: Data) -> ReleaseInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagName = root["tag_name"] as? String,
              let htmlStr = root["html_url"] as? String,
              let htmlURL = URL(string: htmlStr),
              let assets = root["assets"] as? [[String: Any]] else {
            return nil
        }

        var dmgURL: URL?
        var dmgName: String?
        var shaURL: URL?

        for asset in assets {
            guard let name = asset["name"] as? String,
                  let dlStr = asset["browser_download_url"] as? String,
                  let dlURL = URL(string: dlStr) else {
                continue
            }
            let lower = name.lowercased()
            if lower.hasSuffix(".dmg") {
                // Prefer universal DMG if multiple DMGs exist
                if dmgURL == nil || lower.contains("universal") {
                    dmgURL = dlURL
                    dmgName = name
                }
            } else if lower.hasSuffix(".dmg.sha256") {
                if shaURL == nil || lower.contains("universal") {
                    shaURL = dlURL
                }
            }
        }

        guard let finalDmgURL = dmgURL, let finalDmgName = dmgName else { return nil }
        let cleanVersion = tagName.hasPrefix("v") || tagName.hasPrefix("V") ? String(tagName.dropFirst()) : tagName
        let notes = (root["body"] as? String) ?? ""

        return ReleaseInfo(
            tagName: tagName,
            version: cleanVersion,
            htmlURL: htmlURL,
            dmgURL: finalDmgURL,
            dmgFileName: finalDmgName,
            sha256URL: shaURL,
            notes: notes
        )
    }

    // MARK: - Download, Verify, and Install DMG

    func installAvailableUpdate() {
        guard case let .available(release) = state else { return }
        startDownload(release: release)
    }

    private func startDownload(release: ReleaseInfo) {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tokubar-update-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        } catch {
            state = .failed("Unable to create temp directory.")
            return
        }

        activeRelease = release
        downloadTempDir = tmpDir
        state = .downloading(release, progress: 0.0)

        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        downloadSession = session

        var req = URLRequest(url: release.dmgURL)
        req.setValue("TokuBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: req)
        activeDownloadTask = task
        task.resume()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let release = activeRelease, totalBytesExpectedToWrite > 0 else { return }
        let progress = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        state = .downloading(release, progress: progress)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let release = activeRelease, let tmpDir = downloadTempDir else { return }
        let dmgDest = tmpDir.appendingPathComponent(release.dmgFileName)

        do {
            if FileManager.default.fileExists(atPath: dmgDest.path) {
                try FileManager.default.removeItem(at: dmgDest)
            }
            try FileManager.default.moveItem(at: location, to: dmgDest)
        } catch {
            cleanupTemp(tmpDir)
            state = .failed("Failed to save downloaded DMG.")
            return
        }

        downloadSession?.finishTasksAndInvalidate()
        downloadSession = nil
        activeDownloadTask = nil

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.verifyAndInstall(dmgURL: dmgDest, tmpDir: tmpDir, release: release)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error else { return }
        if let tmp = downloadTempDir { cleanupTemp(tmp) }
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        activeDownloadTask = nil
        state = .failed("Download failed: \(error.localizedDescription)")
    }

    private func verifyAndInstall(dmgURL: URL, tmpDir: URL, release: ReleaseInfo) {
        state = .verifying(release)

        // 1. Optional SHA-256 verification against release .sha256 asset
        if let shaURL = release.sha256URL {
            do {
                let expectedText = try String(contentsOf: shaURL, encoding: .utf8)
                let expectedHash = expectedText
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .split(whereSeparator: { $0 == " " || $0 == "\t" })
                    .first
                    .map(String.init)?
                    .lowercased()

                let dmgData = try Data(contentsOf: dmgURL)
                let actualHash = SHA256.hash(data: dmgData).map { String(format: "%02x", $0) }.joined()

                if let expected = expectedHash, expected.count == 64, actualHash != expected {
                    cleanupTemp(tmpDir)
                    state = .failed("SHA-256 checksum mismatch. Update aborted.")
                    return
                }
            } catch {
                cleanupTemp(tmpDir)
                state = .failed("Checksum verification failed: \(error.localizedDescription)")
                return
            }
        }

        // 2. Mount DMG silently into isolated mountpoint
        state = .installing(release)
        let mountDir = tmpDir.appendingPathComponent("mount", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)
        } catch {
            cleanupTemp(tmpDir)
            state = .failed("Unable to prepare mount directory.")
            return
        }

        let attachExit = runTool("/usr/bin/hdiutil", args: [
            "attach", dmgURL.path,
            "-nobrowse", "-quiet",
            "-mountpoint", mountDir.path,
        ])
        guard attachExit == 0 else {
            cleanupTemp(tmpDir)
            state = .failed("Failed to mount update DMG.")
            return
        }

        let newApp = mountDir.appendingPathComponent("TokuBar.app")
        guard FileManager.default.fileExists(atPath: newApp.path) else {
            _ = runTool("/usr/bin/hdiutil", args: ["detach", mountDir.path, "-quiet"])
            cleanupTemp(tmpDir)
            state = .failed("TokuBar.app not found inside DMG.")
            return
        }

        // Verify signature of extracted app bundle before replacing current app
        let verifyExit = runTool("/usr/bin/codesign", args: ["--verify", "--deep", "--strict", newApp.path])
        guard verifyExit == 0 else {
            _ = runTool("/usr/bin/hdiutil", args: ["detach", mountDir.path, "-quiet"])
            cleanupTemp(tmpDir)
            state = .failed("Code signature verification failed.")
            return
        }

        // Determine destination bundle path (replace current bundle if writable, else /Applications/TokuBar.app)
        let currentBundlePath = Bundle.main.bundlePath
        let targetAppPath: String
        if currentBundlePath.hasSuffix(".app"),
           FileManager.default.isWritableFile(atPath: URL(fileURLWithPath: currentBundlePath).deletingLastPathComponent().path) {
            targetAppPath = currentBundlePath
        } else {
            targetAppPath = "/Applications/TokuBar.app"
        }

        let targetParent = URL(fileURLWithPath: targetAppPath).deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: targetParent) else {
            _ = runTool("/usr/bin/hdiutil", args: ["detach", mountDir.path, "-quiet"])
            cleanupTemp(tmpDir)
            state = .failed("No write permission for \(targetParent). Download manually from GitHub.")
            return
        }

        // 3. Launch detached helper script to swap app after current PID exits and relaunch
        let pid = ProcessInfo.processInfo.processIdentifier
        let scriptPath = tmpDir.appendingPathComponent("install_update.sh")
        let script = """
        #!/bin/sh
        PID="$1"
        SRC_APP="$2"
        DST_APP="$3"
        MOUNT_DIR="$4"
        TMP_DIR="$5"

        # Wait up to 10s for running TokuBar to exit
        i=0
        while kill -0 "$PID" 2>/dev/null && [ $i -lt 50 ]; do
          sleep 0.2
          i=$((i + 1))
        done

        BACKUP="${DST_APP}.tokubar-backup"
        rm -rf "$BACKUP"
        if [ -d "$DST_APP" ]; then
          mv "$DST_APP" "$BACKUP" || exit 1
        fi

        if cp -R "$SRC_APP" "$DST_APP"; then
          rm -rf "$BACKUP"
          xattr -dr com.apple.quarantine "$DST_APP" 2>/dev/null || true
          /usr/bin/hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null || true
          rm -rf "$TMP_DIR"
          open "$DST_APP"
        else
          if [ -d "$BACKUP" ]; then
            mv "$BACKUP" "$DST_APP"
          fi
          /usr/bin/hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null || true
          rm -rf "$TMP_DIR"
        fi
        """

        do {
            try script.write(to: scriptPath, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
            launcher.arguments = [scriptPath.path, "\(pid)", newApp.path, targetAppPath, mountDir.path, tmpDir.path]
            launcher.standardInput = FileHandle.nullDevice
            launcher.standardOutput = FileHandle.nullDevice
            launcher.standardError = FileHandle.nullDevice
            try launcher.run()
        } catch {
            _ = runTool("/usr/bin/hdiutil", args: ["detach", mountDir.path, "-quiet"])
            cleanupTemp(tmpDir)
            state = .failed("Failed to launch installer helper.")
            return
        }

        // Terminate cleanly so the detached script completes the swap & relaunches
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }

    private func runTool(_ path: String, args: [String]) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return -1
        }
    }

    private func cleanupTemp(_ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - Synchronous CLI Check (`--check-update`)

    func checkSyncForCLI() -> String {
        let sem = DispatchSemaphore(value: 0)
        var output = "Failed to check updates."
        let apiURL = URL(string: "https://api.github.com/repos/\(Self.repoOwner)/\(Self.repoName)/releases/latest")!
        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("TokuBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 12

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            defer { sem.signal() }
            guard let self = self else { return }
            if let error = error {
                output = "Error: \(error.localizedDescription)"
                return
            }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data = data,
                  let release = Self.parseReleaseJSON(data: data) else {
                output = "HTTP error or no DMG release found."
                return
            }
            let cmp = Self.compareSemver(release.version, self.currentVersion)
            if cmp == .orderedDescending {
                output = "Update available: v\(release.version) (current: v\(self.currentVersion)) -> \(release.dmgURL.absoluteString)"
            } else {
                output = "Up to date: v\(self.currentVersion) (latest release: v\(release.version))"
            }
        }.resume()
        _ = sem.wait(timeout: .now() + 15)
        return output
    }
}
