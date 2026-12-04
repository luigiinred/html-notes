import CryptoKit
import Foundation
import SQLite3

struct NoteVersion: Identifiable, Codable, Hashable, Sendable {
    enum Source: String, Codable, Sendable {
        case original, you, agent, outside, restore

        var title: String {
            switch self {
            case .original: "Before your edits"
            case .you: "You edited"
            case .agent: "Agent edited"
            case .outside: "Changed outside the app"
            case .restore: "Restored an older version"
            }
        }

        var symbol: String {
            switch self {
            case .original: "doc"
            case .you: "pencil"
            case .agent: "sparkles"
            case .outside: "arrow.triangle.2.circlepath"
            case .restore: "clock.arrow.circlepath"
            }
        }
    }

    var id: UUID
    var date: Date
    var source: Source
    var size: Int
}

/// Snapshots of every note's text in one SQLite database per library, kept on this device under Application Support.
/// Edits from the same source within a few minutes of each other fold into one version, up to `batchLimit` long.
final class VersionHistory: @unchecked Sendable {
    static let mergeWindow: TimeInterval = 5 * 60
    static let batchLimit: TimeInterval = 30 * 60
    static let batched: Set<NoteVersion.Source> = [.you, .agent, .outside]
    static let limit = 200

    private var db: OpaquePointer?
    private let lock = NSLock()
    private let legacy: URL
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(libraryRoot: URL, base: URL? = nil) {
        let support = base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "HTML Notes", directoryHint: .isDirectory).appending(path: "History", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let name = Self.hash(libraryRoot.standardizedFileURL.path)
        let file = support.appending(path: name + ".sqlite")
        legacy = support.appending(path: name, directoryHint: .isDirectory)
        if sqlite3_open(file.path, &db) != SQLITE_OK {
            sqlite3_close(db)
            db = nil
            try? FileManager.default.removeItem(at: file)
            if sqlite3_open(file.path, &db) != SQLITE_OK { sqlite3_close(db); db = nil }
        }
        exec("""
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS versions (
                id TEXT PRIMARY KEY, path TEXT NOT NULL, seq INTEGER NOT NULL,
                date REAL NOT NULL, source TEXT NOT NULL, size INTEGER NOT NULL, text TEXT NOT NULL);
            CREATE INDEX IF NOT EXISTS versions_path ON versions (path, seq);
            """)
        exec("ALTER TABLE versions ADD COLUMN started REAL")
    }

    deinit { sqlite3_close(db) }

    func versions(for path: String) -> [NoteVersion] {
        locked {
            importLegacy(path)
            var result: [NoteVersion] = []
            query("SELECT id, date, source, size FROM versions WHERE path = ? ORDER BY seq DESC", [path]) { row in
                guard let id = UUID(uuidString: Self.column(row, 0)), let source = NoteVersion.Source(rawValue: Self.column(row, 2)) else { return }
                result.append(NoteVersion(id: id, date: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 1)), source: source, size: Int(sqlite3_column_int64(row, 3))))
            }
            return result
        }
    }

    func text(of version: NoteVersion, path: String) -> String? {
        locked {
            importLegacy(path)
            return latestText("SELECT text FROM versions WHERE id = ? AND path = ?", [version.id.uuidString, path])
        }
    }

    @discardableResult
    func record(_ text: String, path: String, source: NoteVersion.Source, now: Date = .now) -> Bool {
        locked {
            importLegacy(path)
            var last: (id: String, date: Double, source: String, text: String, seq: Int, started: Double)?
            query("SELECT id, date, source, text, seq, started FROM versions WHERE path = ? ORDER BY seq DESC LIMIT 1", [path]) { row in
                let date = sqlite3_column_double(row, 1)
                let started = sqlite3_column_type(row, 5) == SQLITE_NULL ? date : sqlite3_column_double(row, 5)
                last = (Self.column(row, 0), date, Self.column(row, 2), Self.column(row, 3), Int(sqlite3_column_int64(row, 4)), started)
            }
            if let last, last.text == text { return false }
            let stamp = now.timeIntervalSinceReferenceDate
            if let last, Self.batched.contains(source), last.source == source.rawValue,
               stamp - last.date < Self.mergeWindow, stamp - last.started < Self.batchLimit {
                run("UPDATE versions SET date = ?, size = ?, text = ?, started = ? WHERE id = ?", [stamp, text.utf8.count, text, last.started, last.id])
            } else {
                run("INSERT INTO versions (id, path, seq, date, source, size, text, started) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                    [UUID().uuidString, path, (last?.seq ?? 0) + 1, stamp, source.rawValue, text.utf8.count, text, stamp])
                run("""
                    DELETE FROM versions WHERE path = ? AND seq <= (
                        SELECT seq FROM versions WHERE path = ? ORDER BY seq DESC LIMIT 1 OFFSET ?)
                    """, [path, path, Self.limit])
            }
            return true
        }
    }

    func move(from old: String, to new: String) {
        locked {
            importLegacy(old)
            run("DELETE FROM versions WHERE path = ?", [new])
            run("UPDATE versions SET path = ? WHERE path = ?", [new, old])
        }
    }

    func remove(_ path: String) {
        locked {
            run("DELETE FROM versions WHERE path = ?", [path])
            try? FileManager.default.removeItem(at: legacy.appending(path: Self.hash(path), directoryHint: .isDirectory))
        }
    }

    // MARK: Older history

    /// Brings in a note's history from the older folder of index.json and text files, then deletes that folder.
    private func importLegacy(_ path: String) {
        let folder = legacy.appending(path: Self.hash(path), directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        if let data = try? Data(contentsOf: folder.appending(path: "index.json")),
           let list = try? JSONDecoder().decode([NoteVersion].self, from: data) {
            exec("BEGIN")
            for (seq, version) in list.enumerated() {
                guard let text = Library.readText(folder.appending(path: version.id.uuidString + ".txt")) else { continue }
                run("INSERT OR IGNORE INTO versions (id, path, seq, date, source, size, text) VALUES (?, ?, ?, ?, ?, ?, ?)",
                    [version.id.uuidString, path, seq + 1, version.date.timeIntervalSinceReferenceDate, version.source.rawValue, version.size, text])
            }
            exec("COMMIT")
        }
        try? FileManager.default.removeItem(at: folder)
        if (try? FileManager.default.contentsOfDirectory(atPath: legacy.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: legacy)
        }
    }

    // MARK: SQLite

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func exec(_ sql: String) { sqlite3_exec(db, sql, nil, nil, nil) }

    private static func column(_ row: OpaquePointer?, _ index: Int32) -> String {
        sqlite3_column_text(row, index).map { String(cString: $0) } ?? ""
    }

    private func prepare(_ sql: String, _ values: [Any?]) -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        for (i, value) in values.enumerated() {
            let index = Int32(i + 1)
            switch value {
            case let text as String: sqlite3_bind_text(statement, index, text, -1, Self.transient)
            case let number as Int: sqlite3_bind_int64(statement, index, Int64(number))
            case let number as Double: sqlite3_bind_double(statement, index, number)
            default: sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }

    private func run(_ sql: String, _ values: [Any?]) {
        let statement = prepare(sql, values)
        sqlite3_step(statement)
        sqlite3_finalize(statement)
    }

    private func query(_ sql: String, _ values: [Any?], _ row: (OpaquePointer?) -> Void) {
        let statement = prepare(sql, values)
        while sqlite3_step(statement) == SQLITE_ROW { row(statement) }
        sqlite3_finalize(statement)
    }

    private func latestText(_ sql: String, _ values: [Any?]) -> String? {
        var text: String?
        query(sql, values) { text = Self.column($0, 0) }
        return text
    }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
