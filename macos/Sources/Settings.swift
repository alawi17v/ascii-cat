// Adapted from ascii-reef (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) 2026 a0s.
import AppKit

/// Where the Mac keeps the options.
///
/// A small property list of our own, not ScreenSaverDefaults: the saver runs inside the sandboxed
/// legacyScreenSaver, and on macOS 26 the preferences it gets there come up empty whatever was written to
/// them. A file in Application Support is something both the options window and the saver can read back.
enum Settings {
    static let module = "com.alawi17v.AsciiCat"

    /// `~/Library/Application Support/com.alawi17v.AsciiCat/settings.plist`. Inside the sandbox "~" is the
    /// host's container, `~/Library/Containers/com.apple.ScreenSaver.Engine.legacyScreenSaver/Data`.
    static let file: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent(module).appendingPathComponent("settings.plist")
    }()

    /// Tells one version of the file from the next without opening it. An atomic write puts a new file in
    /// place of the old one, hence the inode.
    private struct Stamp: Equatable {
        var inode: UInt64
        var seconds: Int
        var nanoseconds: Int
        var size: Int64
    }

    private static func stamp() -> Stamp? {
        var s = stat()
        guard stat(file.path, &s) == 0 else { return nil }
        return Stamp(inode: UInt64(s.st_ino), seconds: s.st_mtimespec.tv_sec,
                     nanoseconds: s.st_mtimespec.tv_nsec, size: Int64(s.st_size))
    }

    private static var cached: (stamp: Stamp?, values: Preferences)?

    /// The options window and the saver can be different processes, so the file is looked at every time:
    /// one `stat`, and read again only after it has changed.
    static var current: Preferences {
        let now = stamp()
        if let c = cached, c.stamp == now { return c.values }
        var values = Preferences()
        if now != nil, let data = try? Data(contentsOf: file),
           let saved = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] {
            values = Preferences(dictionary: saved)
        }
        cached = (now, values)
        return values
    }

    static func save(_ values: Preferences) {
        // a slider reports every step of a drag
        guard values != current else { return }
        if let data = try? PropertyListSerialization.data(fromPropertyList: values.dictionary, format: .xml, options: 0) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        // if the write failed, the choice still holds while this process lives
        cached = (stamp(), values)
    }

    /// Changes the options and saves them at once.
    static func change(_ edit: (inout Preferences) -> Void) {
        var v = current
        edit(&v)
        save(v)
    }
}
