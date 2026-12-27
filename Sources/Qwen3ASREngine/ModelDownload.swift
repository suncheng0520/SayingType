import CryptoKit
import Foundation

/// Fetches the files of one model into a folder, and proves each is the file expected.
///
/// The weights decide what gets typed, so which weights they are is not left to whatever a
/// URL serves on the day. Every file is named with its exact size and SHA-256, the download
/// is from one pinned revision, and a file that arrives different is deleted, not used.
///
/// A file is written under a temporary name and renamed only once it has been checked, so
/// a download that was interrupted leaves nothing that looks finished. Files that are
/// already present and correct are not fetched again: an interruption costs the file that
/// was in flight and no more.
///
/// This is the one place in the engine that touches the network, and it is reached only
/// when the model is not on disk. It sends nothing about the user: a plain GET for each
/// file, with a generic client name.
struct ModelDownload: Sendable {

    struct File: Sendable, Equatable {
        let name: String
        let bytes: Int64
        /// Lowercase hexadecimal.
        let sha256: String
    }

    enum DownloadError: Error, CustomStringConvertible {
        case refused(file: String, status: Int)
        case failed(file: String, reason: String)
        case wrongContent(file: String)

        var description: String {
            switch self {
            case .refused(let file, let status):
                "the server answered \(status) for \(file)"
            case .failed(let file, let reason):
                "downloading \(file) failed: \(reason)"
            case .wrongContent(let file):
                """
                \(file) arrived but is not the file expected, so it was discarded. Either the \
                download was damaged or the model was changed where it is published
                """
            }
        }
    }

    /// Where the files are, ending in a slash. A file's URL is this plus its name.
    let source: URL
    let files: [File]
    let destination: URL

    /// Fetches whatever is missing or wrong. `progress` runs from 0 to 1 by bytes.
    func run(progress: @Sendable @escaping (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let total = max(1, files.reduce(0) { $0 + $1.bytes })
        var finished: Int64 = 0
        progress(0)
        for file in files {
            let target = destination.appendingPathComponent(file.name)
            if !Self.matches(target, file) {
                let before = finished
                try await fetch(file, to: target) { fraction in
                    progress(Double(before + Int64(Double(file.bytes) * fraction)) / Double(total))
                }
            }
            finished += file.bytes
            progress(Double(finished) / Double(total))
        }
    }

    /// Whether every file is present at its expected size. Sizes only, so that it is cheap
    /// enough to ask on every launch; the content was checked when it was downloaded.
    func isComplete() -> Bool {
        files.allSatisfy { file in
            let path = destination.appendingPathComponent(file.name).path
            let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int64
            return size == file.bytes
        }
    }

    // MARK: - Private

    private func fetch(
        _ file: File, to target: URL, fraction: @Sendable @escaping (Double) -> Void
    ) async throws {
        var request = URLRequest(url: source.appendingPathComponent(file.name))
        request.setValue("SayingType", forHTTPHeaderField: "User-Agent")
        let partial = destination.appendingPathComponent(file.name + ".partial")
        try? FileManager.default.removeItem(at: partial)

        // Holds the running download so that cancelling the caller cancels it too. Without
        // this, giving up on a model that is taking too long would leave gigabytes still
        // arriving in the background.
        let running = Running()
        let response: URLResponse = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = URLSession.shared.downloadTask(with: request) {
                    location, response, error in
                    running.finish()
                    guard let location, let response else {
                        continuation.resume(
                            throwing: DownloadError.failed(
                                file: file.name,
                                reason: error?.localizedDescription ?? "no response"))
                        return
                    }
                    // The temporary file is deleted when this handler returns, so it is
                    // moved here and not after.
                    do {
                        try FileManager.default.moveItem(at: location, to: partial)
                        continuation.resume(returning: response)
                    } catch {
                        continuation.resume(
                            throwing: DownloadError.failed(
                                file: file.name, reason: error.localizedDescription))
                    }
                }
                running.start(
                    task,
                    watching: task.progress.observe(\.fractionCompleted) { progress, _ in
                        fraction(progress.fractionCompleted)
                    })
            }
        } onCancel: {
            running.cancel()
        }

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: partial)
            throw DownloadError.refused(file: file.name, status: http.statusCode)
        }
        guard Self.matches(partial, file) else {
            try? FileManager.default.removeItem(at: partial)
            throw DownloadError.wrongContent(file: file.name)
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: partial, to: target)
    }

    /// One download in flight: the task, and the observation reporting its progress, which
    /// has to be kept alive for exactly as long as the task runs.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionDownloadTask?
        private var observation: NSKeyValueObservation?
        private var cancelled = false

        func start(_ task: URLSessionDownloadTask, watching observation: NSKeyValueObservation) {
            let alreadyCancelled = lock.withLock {
                self.task = task
                self.observation = observation
                return cancelled
            }
            // Cancellation can arrive before the task exists; honour it either way.
            if alreadyCancelled { task.cancel() } else { task.resume() }
        }

        func cancel() {
            lock.withLock {
                cancelled = true
                return task
            }?.cancel()
        }

        func finish() {
            lock.withLock {
                observation?.invalidate()
                observation = nil
                task = nil
            }
        }
    }

    /// Whether the file at `url` has exactly the expected size and content.
    static func matches(_ url: URL, _ file: File) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64
        guard size == file.bytes, let digest = sha256(of: url) else { return false }
        return digest == file.sha256.lowercased()
    }

    /// Read a megabyte at a time, so that a file of gigabytes is never held in memory.
    ///
    /// - Parameter isCancelled: asked before each megabyte; when it says yes, nil.
    static func sha256(of url: URL, isCancelled: () -> Bool = { false }) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            if isCancelled() { return nil }
            // Reading returns nil at the end of the file, which is not a failure, so the
            // two have to be told apart.
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: 1 << 20)
            } catch {
                return nil
            }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
