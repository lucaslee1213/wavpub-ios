import Foundation
import Combine

/// Downloads episode audio into Application Support/Media and plays it back locally.
/// Files stay on the user's device only and are excluded from iCloud backup.
final class DownloadManager: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published private(set) var records: [String: DownloadRecord] = [:]
    @Published private(set) var active: [String: ActiveDownload] = [:]
    @Published private(set) var lastError: String?

    private var tasks: [Int: URLSessionDownloadTask] = [:]
    private var episodeForTask: [Int: String] = [:]
    private var waiters: [String: [CheckedContinuation<URL?, Never>]] = [:]
    private var session: URLSession!

    override init() {
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60 * 60 * 4
        config.waitsForConnectivity = true
        // Delegate callbacks and observable state live on the main queue, which keeps
        // records / active dictionaries single-threaded; file moves are same-volume renames.
        session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        loadRecords()
        cleanOrphanFiles()
    }

    // MARK: Public API

    func localURL(for episodeID: String) -> URL? {
        guard let record = records[episodeID] else { return nil }
        let url = Self.mediaDirectory.appendingPathComponent(record.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func phase(for episodeID: String) -> DownloadPhase {
        if let current = active[episodeID] {
            if current.phase == .failed { return .failed }
            return .downloading
        }
        return records[episodeID] != nil ? .completed : .notDownloaded
    }

    func activeState(for episodeID: String) -> ActiveDownload? { active[episodeID] }

    var totalBytes: Int64 {
        records.values.reduce(0) { $0 + $1.totalBytes }
    }

    var completedRecords: [DownloadRecord] {
        records.values.sorted { $0.createdAt > $1.createdAt }
    }

    func startDownload(episode: Episode) {
        // A record whose file disappeared must not block a fresh download.
        if localURL(for: episode.cacheKey) != nil || active[episode.cacheKey]?.phase == .downloading { return }
        guard let url = URL(string: episode.audioURL) else {
            fail(episode.cacheKey, message: "音频地址无效")
            return
        }
        let ext = Self.fileExtension(for: url, hint: episode.audioURL)
        let fileName = "\(Self.safeFileName(episode.cacheKey)).\(ext)"
        let record = DownloadRecord(
            episodeID: episode.cacheKey,
            title: episode.title,
            showTitle: episode.showTitle,
            cover: episode.cover,
            fileName: fileName,
            totalBytes: Int64(episode.durationSec) * 16000,
            createdAt: Date(),
            durationSec: episode.durationSec
        )
        records[episode.cacheKey] = record
        active[episode.cacheKey] = ActiveDownload(progress: 0, receivedBytes: 0, totalBytes: 0, phase: .downloading, error: nil)
        lastError = nil
        saveRecords()
        var request = URLRequest(url: url)
        request.setValue("WavPubCompanion/0.1 (iOS podcast client; offline cache)", forHTTPHeaderField: "User-Agent")
        request.setValue("audio/*,*/*", forHTTPHeaderField: "Accept")
        let task = session.downloadTask(with: request)
        task.taskDescription = episode.cacheKey
        tasks[task.taskIdentifier] = task
        episodeForTask[task.taskIdentifier] = episode.cacheKey
        task.resume()
    }

    func cancelDownload(episodeID: String) {
        clearFailure(for: episodeID)
        let taskIDs = episodeForTask.compactMap { $0.value == episodeID ? $0.key : nil }
        for taskID in taskIDs {
            tasks[taskID]?.cancel()
            tasks[taskID] = nil
            episodeForTask[taskID] = nil
        }
        active[episodeID] = nil
        if let _ = records[episodeID], localURL(for: episodeID) == nil {
            records[episodeID] = nil
            saveRecords()
        }
        resumeWaiters(episodeID, url: nil)
    }

    /// Clears a failed download state so the user can retry.
    func clearFailure(for episodeID: String) {
        if active[episodeID]?.phase == .failed {
            active[episodeID] = nil
            if localURL(for: episodeID) == nil {
                records[episodeID] = nil
                saveRecords()
            }
            lastError = nil
        }
    }

    func delete(episodeID: String) {
        cancelDownload(episodeID: episodeID)
        if let record = records[episodeID] {
            let url = Self.mediaDirectory.appendingPathComponent(record.fileName)
            try? FileManager.default.removeItem(at: url)
        }
        records[episodeID] = nil
        active[episodeID] = nil
        saveRecords()
    }

    func deleteAll() {
        for id in Array(records.keys) { delete(episodeID: id) }
    }

    /// Ensures audio is cached locally and resolves with the local file URL.
    func ensureLocalFile(for episode: Episode) async -> URL? {
        if let local = localURL(for: episode.cacheKey) { return local }
        if phase(for: episode.cacheKey) == .failed { active[episode.cacheKey] = nil }
        startDownload(episode: episode)
        let key = episode.cacheKey
        if active[key]?.phase == .failed { return nil }
        return await withCheckedContinuation { continuation in
            waiters[key, default: []].append(continuation)
        }
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let taskID = downloadTask.taskIdentifier
        guard let episodeID = episodeForTask[taskID] ?? downloadTask.taskDescription else { return }
        let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : 0
        let progress = expected > 0 ? min(1, Double(totalBytesWritten) / Double(expected)) : 0
        var state = self.active[episodeID] ?? ActiveDownload(progress: 0, receivedBytes: 0, totalBytes: 0, phase: .downloading, error: nil)
        state.progress = progress
        state.receivedBytes = totalBytesWritten
        state.totalBytes = expected
        state.phase = .downloading
        self.active[episodeID] = state
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let taskID = downloadTask.taskIdentifier
        defer {
            tasks[taskID] = nil
            episodeForTask[taskID] = nil
        }
        guard let episodeID = episodeForTask[taskID] ?? downloadTask.taskDescription,
              let record = records[episodeID] else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else {
            fail(episodeID, message: "下载失败（HTTP \(status)）")
            return
        }
        // URLSession only guarantees `location` exists until this delegate
        // method returns, so the move must happen synchronously here.
        let destination = Self.mediaDirectory.appendingPathComponent(record.fileName)
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableURL = destination
            try? mutableURL.setResourceValues(values)
            let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value ?? 0
            var updated = record
            updated.totalBytes = size
            records[episodeID] = updated
            active[episodeID] = ActiveDownload(progress: 1, receivedBytes: size, totalBytes: size, phase: .completed, error: nil)
            saveRecords()
            resumeWaiters(episodeID, url: destination)
        } catch {
            fail(episodeID, message: "保存音频失败：\(error.localizedDescription)")
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let taskID = task.taskIdentifier
        defer {
            tasks[taskID] = nil
            episodeForTask[taskID] = nil
        }
        guard let error else { return }
        guard let episodeID = episodeForTask[taskID] ?? task.taskDescription else { return }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        fail(episodeID, message: "下载中断：\(error.localizedDescription)")
    }

    // MARK: Private

    private func fail(_ episodeID: String, message: String) {
        active[episodeID] = ActiveDownload(progress: 0, receivedBytes: 0, totalBytes: 0, phase: .failed, error: message)
        lastError = message
        if localURL(for: episodeID) == nil { records[episodeID] = nil; saveRecords() }
        resumeWaiters(episodeID, url: nil)
    }

    private func resumeWaiters(_ episodeID: String, url: URL?) {
        let pending = waiters.removeValue(forKey: episodeID) ?? []
        pending.forEach { $0.resume(returning: url) }
    }

    private static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WavPub", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private static var mediaDirectory: URL {
        var dir = supportDirectory.appendingPathComponent("Media", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if var values = try? dir.resourceValues(forKeys: [.isExcludedFromBackupKey]), values.isExcludedFromBackup != true {
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
        }
        return dir
    }

    private static var recordsURL: URL { supportDirectory.appendingPathComponent("downloads.json") }

    private static func safeFileName(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scalars = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let name = String(scalars)
        return name.isEmpty ? UUID().uuidString : String(name.prefix(120))
    }

    private static func fileExtension(for url: URL, hint: String) -> String {
        let ext = url.pathExtension.lowercased()
        if ["m4a", "mp3", "aac", "wav", "mp4", "flac", "ogg"].contains(ext) { return ext }
        return "m4a"
    }

    private func loadRecords() {
        guard let data = try? Data(contentsOf: Self.recordsURL),
              let decoded = try? JSONDecoder().decode([String: DownloadRecord].self, from: data) else { return }
        records = decoded.filter { _, record in
            FileManager.default.fileExists(atPath: Self.mediaDirectory.appendingPathComponent(record.fileName).path)
        }
    }

    private func saveRecords() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: Self.recordsURL, options: .atomic)
    }

    private func cleanOrphanFiles() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: Self.mediaDirectory, includingPropertiesForKeys: nil) else { return }
        let known = Set(records.values.map(\.fileName))
        for file in files where !known.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
