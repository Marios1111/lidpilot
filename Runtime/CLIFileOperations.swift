import Foundation
import Darwin
import LidPilotCore

public enum CLIFileOperations {
    public static func hookInstallation(at url: URL, source: WorkloadSource, executable: URL) throws -> HookConfiguration.Installation {
        let url = try linkedConfiguration(at: url, source: source) ?? url
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return .missing }
            throw ControlError.unsafePath
        }
        return try HookConfiguration.installation(readHooks(at: url, expected: info), source: source,
            executable: executable.resolvingSymlinksInPath().path)
    }

    // Accept one owned link to an existing JSON file inside this Codex home.
    // Never resolve a chain or let another user redirect any path component.
    public static func linkedConfiguration(at url: URL, source: WorkloadSource) throws -> URL? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw ControlError.unsafePath
        }
        guard info.st_mode & S_IFMT == S_IFLNK else { return nil }
        let root = url.deletingLastPathComponent()
        guard source == .codex, url.lastPathComponent == "hooks.json", info.st_uid == getuid(),
              info.st_nlink == 1, isCanonical(root) else { throw ControlError.unsafePath }
        let path = try FileManager.default.destinationOfSymbolicLink(atPath: url.path)
        let target = URL(fileURLWithPath: path, isDirectory: false, relativeTo: root).absoluteURL
        guard target.path.hasPrefix(root.path + "/"), target.pathExtension == "json",
              !path.split(separator: "/").contains(".."), isCanonical(target)
        else { throw ControlError.unsafePath }
        var directory = target.deletingLastPathComponent()
        while true {
            guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  info.st_uid == getuid(), info.st_mode & 0o022 == 0 else { throw ControlError.unsafePath }
            if directory.path == root.path { break }
            directory.deleteLastPathComponent()
        }
        var referred = stat()
        guard lstat(target.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              stat(url.path, &referred) == 0, referred.st_ino == info.st_ino, referred.st_dev == info.st_dev
        else { throw ControlError.unsafePath }
        return target
    }

    private static func isCanonical(_ url: URL) -> Bool {
        guard let resolved = realpath(url.path, nil) else { return false }
        defer { free(resolved) }
        return String(cString: resolved) == url.path
    }

    private static func readHooks(at url: URL, expected: stat) throws -> Data {
        guard expected.st_mode & S_IFMT == S_IFREG, expected.st_uid == getuid(), expected.st_nlink == 1,
              expected.st_mode & 0o022 == 0, expected.st_size <= HookConfiguration.maximumBytes else { throw ControlError.unsafePath }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw ControlError.unsafePath }
        defer { close(fd) }
        var opened = stat()
        guard fstat(fd, &opened) == 0, opened.st_ino == expected.st_ino, opened.st_dev == expected.st_dev else { throw ControlError.busy }
        let data = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: HookConfiguration.maximumBytes + 1) ?? Data()
        guard data.count <= HookConfiguration.maximumBytes else { throw ControlError.oversized }
        guard data.count == expected.st_size else { throw ControlError.busy }
        return data
    }

    public static func export(_ data: Data, to url: URL) throws {
        try withNewFile(at: url.path) { try write(data, fd: $0) }
    }

    static func withNewFile(at path: String, in directory: Int32 = AT_FDCWD, _ body: (Int32) throws -> Void) throws {
        let fd = openat(directory, path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ControlError.conflictError }
        defer { close(fd) }
        do {
            try body(fd)
        } catch {
            if sameFile(fd, at: path, in: directory) { unlinkat(directory, path, 0) }
            throw error
        }
    }

    private static func sameFile(_ fd: Int32, at path: String, in directory: Int32) -> Bool {
        var opened = stat(), current = stat()
        return fstat(fd, &opened) == 0 && fstatat(directory, path, &current, AT_SYMLINK_NOFOLLOW) == 0 &&
            opened.st_dev == current.st_dev && opened.st_ino == current.st_ino
    }

    public static func install(executable: URL, directory: URL, remove: Bool = false) throws {
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o022 == 0 else { throw ControlError.unsafePath }
        let link = directory.appendingPathComponent("lidpilot").path
        let target = executable.resolvingSymlinksInPath().path
        if remove {
            guard lstat(link, &info) == 0, info.st_mode & S_IFMT == S_IFLNK,
                  try FileManager.default.destinationOfSymbolicLink(atPath: link) == target else { throw ControlError.unsafePath }
            guard unlink(link) == 0 else { throw ControlError.unsafePath }
        } else {
            guard FileManager.default.isExecutableFile(atPath: target) else { throw ControlError.unavailable }
            guard symlink(target, link) == 0 else { throw ControlError.conflictError }
        }
    }

    public static func configureHooks(at url: URL, source: WorkloadSource, version: String, executable: URL, install: Bool,
                                      confirmedTarget: URL? = nil) throws {
        let config = url
        guard try linkedConfiguration(at: config, source: source) == confirmedTarget else { throw ControlError.unsafePath }
        let url = confirmedTarget ?? config
        let parent = url.deletingLastPathComponent()
        var directory = stat()
        guard lstat(parent.path, &directory) == 0, directory.st_mode & S_IFMT == S_IFDIR,
              directory.st_uid == getuid(), directory.st_mode & 0o022 == 0 else { throw ControlError.unsafePath }
        var original = stat()
        let exists = lstat(url.path, &original) == 0
        guard exists || (errno == ENOENT && confirmedTarget == nil) else { throw ControlError.unsafePath }
        var prior: Data?
        if exists {
            prior = try readHooks(at: url, expected: original)
        }
        let replacement = try HookConfiguration.updated(prior, source: source, version: version,
            executable: executable.resolvingSymlinksInPath().path, install: install)
        guard install || exists, replacement != prior else { return }
        let temporary = parent.appendingPathComponent(".lidpilot-hooks-\(UUID().uuidString)")
        try export(replacement, to: temporary)
        defer { unlink(temporary.path) }
        var current = stat()
        if exists {
            guard try linkedConfiguration(at: config, source: source) == confirmedTarget,
                  lstat(url.path, &current) == 0, current.st_ino == original.st_ino, current.st_dev == original.st_dev,
                  try readHooks(at: url, expected: current) == prior else { throw ControlError.busy }
            guard rename(temporary.path, url.path) == 0 else { throw ControlError.unsafePath }
        } else {
            // An exclusive hard link publishes without overwriting a config
            // created concurrently by the agent or another installation.
            guard link(temporary.path, url.path) == 0 else { throw ControlError.busy }
        }
    }

    private static func write(_ data: Data, fd: Int32) throws {
        try data.withUnsafeBytes { bytes in
            var written = 0
            while written < bytes.count {
                let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: written), bytes.count - written)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { throw ControlError.unsafePath }
                written += n
            }
        }
        guard fsync(fd) == 0 else { throw ControlError.unsafePath }
    }
}

private extension ControlError {
    static var conflictError: NSError { NSError(domain: "com.lidpilot.cli", code: 73, userInfo: [NSLocalizedDescriptionKey: "The destination already exists or cannot be written. Nothing was overwritten."]) }
}
