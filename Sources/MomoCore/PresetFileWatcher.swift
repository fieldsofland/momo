import Foundation

/// Calls `onChange` on the main queue shortly after a file is created, rewritten, replaced, or removed.
///
/// Atomic saves swap in a new inode, so the parent directory is watched for replacement and the file itself
/// for in-place edits. Watching costs nothing while the file is idle.
public final class PresetFileWatcher: @unchecked Sendable {
    private let fileURL: URL
    private let onChange: @Sendable () -> Void
    // All state below is confined to `queue`
    private let queue = DispatchQueue(label: "momo.preset-watcher")
    private var directorySource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var lastStamp: Stamp?

    private struct Stamp: Equatable {
        let inode: UInt64
        let size: Int64
        let seconds: Int
        let nanoseconds: Int
    }

    public init(fileURL: URL, onChange: @escaping @Sendable () -> Void) {
        self.fileURL = fileURL
        self.onChange = onChange
    }

    public func start() {
        queue.sync {
            guard directorySource == nil else { return }
            let directory = fileURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            lastStamp = currentStamp()
            directorySource = makeSource(path: directory.path, mask: .write)
            fileSource = makeSource(path: fileURL.path, mask: [.write, .extend])
        }
    }

    public func stop() {
        queue.sync {
            pending?.cancel()
            pending = nil
            directorySource?.cancel()
            directorySource = nil
            fileSource?.cancel()
            fileSource = nil
        }
    }

    private func makeSource(path: String, mask: DispatchSource.FileSystemEvent) -> DispatchSourceFileSystemObject? {
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: mask, queue: queue)
        source.setEventHandler { [weak self] in self?.scheduleCheck() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    private func scheduleCheck() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.check() }
        pending = work
        queue.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func check() {
        guard directorySource != nil else { return }
        // The directory also holds takes and config, so only report real changes to this file
        let stamp = currentStamp()
        guard stamp != lastStamp else { return }
        if stamp?.inode != lastStamp?.inode {
            fileSource?.cancel()
            fileSource = makeSource(path: fileURL.path, mask: [.write, .extend])
        }
        lastStamp = stamp
        DispatchQueue.main.async(execute: onChange)
    }

    private func currentStamp() -> Stamp? {
        var info = stat()
        guard stat(fileURL.path, &info) == 0 else { return nil }
        return Stamp(
            inode: info.st_ino,
            size: info.st_size,
            seconds: info.st_mtimespec.tv_sec,
            nanoseconds: info.st_mtimespec.tv_nsec
        )
    }

    deinit {
        directorySource?.cancel()
        fileSource?.cancel()
    }
}
