import Darwin
import Foundation

/// Low-latency file system watcher using kernel kqueue (`DispatchSourceFileSystemObject`)
/// to react to active agent log writes within ~60ms instead of waiting for a poll timer.
final class ActiveFileWatcher {
    private let queue = DispatchQueue(label: "com.tokubar.filewatch", qos: .utility)
    private var watchedPaths: Set<String> = []
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var pendingDebounce: DispatchWorkItem?
    private var isBurstPending = false
    private var hasTrailingEvent = false
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    deinit {
        stopAll()
    }

    /// Updates the watched file set. For SQLite DBs (OpenCode), automatically watches `-wal` too.
    func watch(paths: [String]) {
        queue.async { [weak self] in
            guard let self = self else { return }
            var desired = Set<String>()
            for path in paths where !path.isEmpty {
                desired.insert(path)
                if path.hasSuffix(".db") {
                    let wal = path + "-wal"
                    if FileManager.default.fileExists(atPath: wal) {
                        desired.insert(wal)
                    }
                }
            }

            if desired == self.watchedPaths { return }

            // Cancel removed watchers
            for removed in self.watchedPaths.subtracting(desired) {
                self.sources[removed]?.cancel()
                self.sources.removeValue(forKey: removed)
            }

            // Start new watchers
            for added in desired.subtracting(self.watchedPaths) {
                self.startWatching(path: added)
            }
            self.watchedPaths = desired
        }
    }

    func stopAll() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.pendingDebounce?.cancel()
            self.pendingDebounce = nil
            self.isBurstPending = false
            self.hasTrailingEvent = false
            for (_, src) in self.sources {
                src.cancel()
            }
            self.sources.removeAll()
            self.watchedPaths.removeAll()
        }
    }

    private func startWatching(path: String) {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .rename, .delete],
            queue: queue
        )

        source.setEventHandler { [weak self, weak source] in
            guard let self = self else { return }
            let flags = source?.data ?? []
            if flags.contains(.delete) || flags.contains(.rename) {
                // Re-arm after rotation/atomic replace
                self.sources[path]?.cancel()
                self.sources.removeValue(forKey: path)
                self.watchedPaths.remove(path)
                self.queue.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    guard let self = self else { return }
                    if FileManager.default.fileExists(atPath: path) {
                        self.startWatching(path: path)
                        self.watchedPaths.insert(path)
                    }
                }
            }
            self.triggerDebounced()
        }

        source.setCancelHandler {
            close(fd)
        }

        sources[path] = source
        source.resume()
    }

    private func triggerDebounced() {
        // Coalesced leading+trailing throttle so rapid streaming writes (e.g. SQLite WAL frames)
        // always trigger within 60ms instead of starving a pure trailing-edge debounce.
        if isBurstPending {
            hasTrailingEvent = true
            return
        }
        isBurstPending = true
        hasTrailingEvent = false

        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.onChange()
            if self.hasTrailingEvent {
                self.hasTrailingEvent = false
                let trailing = DispatchWorkItem { [weak self] in
                    guard let self = self else { return }
                    self.isBurstPending = false
                    self.pendingDebounce = nil
                    self.onChange()
                }
                self.pendingDebounce = trailing
                self.queue.asyncAfter(deadline: .now() + 0.12, execute: trailing)
            } else {
                self.isBurstPending = false
                self.pendingDebounce = nil
            }
        }
        pendingDebounce = work
        queue.asyncAfter(deadline: .now() + 0.06, execute: work)
    }
}
