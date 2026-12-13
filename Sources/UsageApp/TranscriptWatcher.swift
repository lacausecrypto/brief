import CoreServices
import Foundation

/// Surveille les transcripts tant que la fenêtre Analyse est ouverte : une écriture déclenche un scan,
/// au plus une fois toutes les 10 s (FSEvents regroupe les écritures d'une session active).
@MainActor
final class TranscriptWatcher {
    struct StartError: LocalizedError {
        let path: String
        var errorDescription: String? { String(localized: "surveillance impossible de \(path)") }
    }

    private var stream: FSEventStreamRef?
    private let latency: CFTimeInterval
    private let onChange: @MainActor () -> Void

    init(latency: CFTimeInterval = 10, onChange: @escaping @MainActor () -> Void) {
        self.latency = latency
        self.onChange = onChange
    }

    var isRunning: Bool { stream != nil }

    func start(_ root: URL) throws {
        guard stream == nil else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<TranscriptWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.onChange() }
        }
        guard let s = FSEventStreamCreate(nil, callback, &context, [root.path] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                                          FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) else {
            throw StartError(path: root.path)
        }
        FSEventStreamSetDispatchQueue(s, .main)
        guard FSEventStreamStart(s) else {
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
            throw StartError(path: root.path)
        }
        stream = s
    }

    func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }
}
