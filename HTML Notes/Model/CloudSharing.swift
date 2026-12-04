import CloudKit
import CoreTransferable
import Foundation
import Observation

/// What a three-way sync does with one file, from its hash here, on the server, and at the last sync.
enum ThreeWay: Equatable {
    case none, pull, deleteLocal, push, deleteRemote, conflict

    static func action(local l: String?, remote r: String?, base b: String?, readOnly: Bool = false) -> ThreeWay {
        if l == r { return .none }
        let action: ThreeWay = switch (l != b, r != b) {
        case (false, true): r == nil ? .deleteLocal : .pull
        case (true, false): l == nil ? (r == nil ? .none : .deleteRemote) : .push
        default: l == nil ? .pull : (r == nil ? .push : .conflict)
        }
        guard readOnly else { return action }
        switch action {
        case .push: return r == nil ? .none : .pull
        case .deleteRemote: return .pull
        default: return action
        }
    }
}

/// A library folder shared through CloudKit: one record zone with a zone-wide share.
struct SharedFolder: Identifiable, Codable, Hashable {
    enum Scope: String, Codable { case owned, received }

    var scope: Scope
    var zoneName: String
    var ownerName: String
    /// Library-relative folder the zone mirrors.
    var path: String
    var title: String
    var participants: [String] = []
    var sharedBy: String?
    var readOnly = false
    var isShared = false

    var id: String { scope.rawValue + "|" + ownerName + "|" + zoneName }
    var zoneID: CKRecordZone.ID { CKRecordZone.ID(zoneName: zoneName, ownerName: ownerName) }

    var subtitle: String {
        if scope == .received { return sharedBy.map { "Shared by \($0)" } ?? "Shared with you" }
        switch participants.count {
        case 0: return "Shared"
        case 1: return "With \(participants[0])"
        default: return "With \(participants[0]) and \(participants.count - 1) other\(participants.count == 2 ? "" : "s")"
        }
    }
}

/// Shares library folders with other iCloud users and keeps each one in sync both ways.
/// The folder on disk stays the working copy; CloudKit holds one record per file.
@MainActor
@Observable
final class CloudSharingService {
    static let containerIdentifier = "iCloud.com.luigiinred.htmlnotes"
    static let receivedFolder = "Shared with Me"

    private(set) var folders: [SharedFolder] = []
    private(set) var lastError: String?
    private(set) var isSyncing = false

    @ObservationIgnored let container: CKContainer?
    @ObservationIgnored private var shares: [String: CKShare] = [:]
    @ObservationIgnored private var state = State()
    @ObservationIgnored private var stateURL: URL?
    @ObservationIgnored private var lastAttempt: Date = .distantPast
    @ObservationIgnored private var lastSignature: Int?
    @ObservationIgnored private var pendingAccepts: [CKShare.Metadata] = []

    init() {
        #if HN_CLOUDKIT
        container = CKContainer(identifier: Self.containerIdentifier)
        #else
        container = nil
        #endif
    }

    /// CloudKit needs a signed build with the iCloud entitlement.
    var isAvailable: Bool { container != nil }

    func folder(at path: String) -> SharedFolder? {
        folders.first { $0.path == path || path.hasPrefix($0.path + "/") }
    }

    func isShared(_ path: String) -> Bool {
        folders.contains { $0.path == path && ($0.isShared || $0.scope == .received) }
    }

    // MARK: Sharing

    /// The share for a folder, creating its zone and share the first time.
    func share(for path: String, in library: Library) async throws -> CKShare {
        guard let container else { throw CloudSharingError.unavailable }
        load(for: library)
        let db = container.privateCloudDatabase
        let title = (path as NSString).lastPathComponent
        var zone = state.zones.values.first { $0.folder.scope == .owned && $0.folder.path == path }
        if zone == nil {
            let zoneID = CKRecordZone.ID(zoneName: "notebook-" + UUID().uuidString, ownerName: CKCurrentUserDefaultName)
            _ = try await db.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
            let notebook = CKRecord(recordType: Record.notebook, recordID: CKRecord.ID(recordName: Record.notebookName, zoneID: zoneID))
            notebook[Field.title] = title
            notebook[Field.path] = path
            _ = try await db.modifyRecords(saving: [notebook], deleting: [])
            let folder = SharedFolder(scope: .owned, zoneName: zoneID.zoneName, ownerName: zoneID.ownerName, path: path, title: title)
            zone = ZoneState(folder: folder)
            state.zones[folder.id] = zone
        }
        guard var zone else { throw CloudSharingError.unavailable }
        if let existing = shares[zone.folder.id] { return existing }
        let share = CKShare(recordZoneID: zone.folder.zoneID)
        share[CKShare.SystemFieldKey.title] = title
        share.publicPermission = .none
        let (saved, _) = try await db.modifyRecords(saving: [share], deleting: [])
        let result = try saved[share.recordID]?.get() as? CKShare ?? share
        shares[zone.folder.id] = result
        zone.folder.isShared = true
        state.zones[zone.folder.id] = zone
        publish()
        Task { await sync(library, force: true) }
        return result
    }

    func existingShare(for path: String) -> CKShare? {
        folders.first { $0.path == path }.flatMap { shares[$0.id] }
    }

    func accept(_ metadata: CKShare.Metadata, library: Library?) async {
        guard let container else { return }
        guard let library else { pendingAccepts.append(metadata); return }
        do {
            _ = try await container.accept(metadata)
            await sync(library, force: true)
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Sync

    /// Syncs when forced, when the library changed, or every 30 seconds to pick up other people's edits.
    func sync(_ library: Library, force: Bool = false) async {
        guard let container, !isSyncing else { return }
        load(for: library)
        let pending = pendingAccepts
        pendingAccepts = []
        for metadata in pending { _ = try? await container.accept(metadata) }
        let signature = Self.signature(of: library)
        guard force || Date.now.timeIntervalSince(lastAttempt) > 30 || signature != lastSignature else { return }
        lastAttempt = .now
        isSyncing = true
        defer { isSyncing = false }
        do {
            guard try await container.accountStatus() == .available else { lastError = "Sign in to iCloud to share folders."; return }
            var changed = false
            for scope in [SharedFolder.Scope.owned, .received] {
                let db = scope == .owned ? container.privateCloudDatabase : container.sharedCloudDatabase
                changed = try await syncDatabase(db, scope: scope, library: library) || changed
            }
            save()
            publish()
            lastError = nil
            if changed { await library.refresh() }
            lastSignature = Self.signature(of: library)
        } catch {
            lastError = error.localizedDescription
            save()
        }
    }

    private func syncDatabase(_ db: CKDatabase, scope: SharedFolder.Scope, library: Library) async throws -> Bool {
        var token = state.databaseTokens[scope.rawValue].flatMap(Self.token(from:))
        var changedZones = Set<CKRecordZone.ID>()
        var moreComing = true
        while moreComing {
            let changes: (modifications: [CKDatabase.DatabaseChange.Modification], deletions: [CKDatabase.DatabaseChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool)
            do {
                changes = try await db.databaseChanges(since: token)
            } catch let error as CKError where error.code == .changeTokenExpired {
                token = nil
                continue
            }
            changedZones.formUnion(changes.modifications.map(\.zoneID))
            for deletion in changes.deletions {
                state.zones = state.zones.filter { $0.value.folder.zoneID != deletion.zoneID }
            }
            token = changes.changeToken
            moreComing = changes.moreComing
        }
        state.databaseTokens[scope.rawValue] = token.flatMap(Self.data(from:))

        for zoneID in changedZones where !state.zones.values.contains(where: { $0.folder.zoneID == zoneID }) {
            let folder = SharedFolder(scope: scope, zoneName: zoneID.zoneName, ownerName: zoneID.ownerName, path: "", title: zoneID.zoneName)
            state.zones[folder.id] = ZoneState(folder: folder)
        }

        var changed = false
        for key in state.zones.keys.sorted() where state.zones[key]?.folder.scope == scope {
            guard var zone = state.zones[key] else { continue }
            var fetched: [String: Data] = [:]
            if changedZones.contains(zone.folder.zoneID) || zone.token == nil {
                do {
                    fetched = try await fetchChanges(db, zone: &zone, library: library)
                } catch let error as CKError where [.zoneNotFound, .userDeletedZone].contains(error.code) {
                    state.zones[key] = nil
                    continue
                }
            }
            guard !zone.folder.path.isEmpty else { state.zones[key] = zone; continue }
            changed = try await merge(db, zone: &zone, fetched: fetched, library: library) || changed
            state.zones[key] = zone
        }
        return changed
    }

    /// Pulls a zone's changed records into `zone.remote`, returning the contents of changed files.
    private func fetchChanges(_ db: CKDatabase, zone: inout ZoneState, library: Library) async throws -> [String: Data] {
        var fetched: [String: Data] = [:]
        var token = zone.token.flatMap(Self.token(from:))
        var moreComing = true
        while moreComing {
            let changes: (modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, any Error>], deletions: [CKDatabase.RecordZoneChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool)
            do {
                changes = try await db.recordZoneChanges(inZoneWith: zone.folder.zoneID, since: token)
            } catch let error as CKError where error.code == .changeTokenExpired {
                token = nil
                zone.remote = [:]
                continue
            }
            for result in changes.modificationResultsByID.values {
                guard let record = try? result.get().record else { continue }
                if let share = record as? CKShare {
                    apply(share, to: &zone.folder)
                    shares[zone.folder.id] = share
                } else if record.recordType == Record.notebook {
                    zone.folder.title = record[Field.title] as? String ?? zone.folder.title
                    if zone.folder.path.isEmpty {
                        zone.folder.path = zone.folder.scope == .owned
                            ? (record[Field.path] as? String ?? zone.folder.title)
                            : uniqueReceivedPath(for: zone.folder.title, library: library)
                    }
                } else if record.recordType == Record.file, let path = record[Field.path] as? String, let hash = record[Field.hash] as? String {
                    zone.remote[path] = RemoteFile(recordName: record.recordID.recordName, hash: hash, system: Self.systemFields(of: record))
                    if let url = (record[Field.content] as? CKAsset)?.fileURL, let data = try? Data(contentsOf: url) { fetched[path] = data }
                }
            }
            for deletion in changes.deletions {
                zone.remote = zone.remote.filter { $0.value.recordName != deletion.recordID.recordName }
                if deletion.recordType == CKRecord.SystemType.share { zone.folder.isShared = false; zone.folder.participants = [] }
            }
            token = changes.changeToken
            moreComing = changes.moreComing
        }
        zone.token = token.flatMap(Self.data(from:))
        return fetched
    }

    /// Three-way merge of the folder on disk against the zone, like the sync server's engine.
    private func merge(_ db: CKDatabase, zone: inout ZoneState, fetched: [String: Data], library: Library) async throws -> Bool {
        let root = library.root.appending(path: zone.folder.path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var cache = SyncEngine.State(local: zone.local)
        let local = SyncEngine.scan(root, cache: &cache)
        zone.local = cache.local
        var saves: [String] = []
        var deletes: [String] = []
        var changed = false
        let device = SyncService.deviceName

        func write(_ path: String) async throws {
            var data = fetched[path]
            if data == nil, let entry = zone.remote[path] {
                let record = try await db.record(for: CKRecord.ID(recordName: entry.recordName, zoneID: zone.folder.zoneID))
                data = (record[Field.content] as? CKAsset)?.fileURL.flatMap { try? Data(contentsOf: $0) }
            }
            guard let data else { return }
            let url = root.appending(path: path, directoryHint: .notDirectory)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Library.coordinatedWrite(data, to: url)
            zone.base[path] = SyncEngine.sha256(data)
            zone.local[path] = nil
            changed = true
        }

        for path in Set(local.keys).union(zone.remote.keys).union(zone.base.keys).sorted() {
            let l = local[path], r = zone.remote[path]?.hash
            switch ThreeWay.action(local: l, remote: r, base: zone.base[path], readOnly: zone.folder.readOnly) {
            case .none:
                zone.base[path] = l
            case .pull:
                try await write(path)
            case .deleteLocal:
                try Library.removeItem(at: root.appending(path: path, directoryHint: .notDirectory))
                zone.base[path] = nil
                changed = true
            case .push:
                saves.append(path)
            case .deleteRemote:
                deletes.append(path)
            case .conflict:
                let copy = SyncEngine.conflictPath(for: path, device: device, date: .now)
                try Library.coordinatedMove(from: root.appending(path: path, directoryHint: .notDirectory), to: root.appending(path: copy, directoryHint: .notDirectory))
                try await write(path)
                if !zone.folder.readOnly { saves.append(copy) }
            }
        }

        for batch in stride(from: 0, to: max(saves.count, deletes.count), by: 100) {
            let saving = saves.dropFirst(batch).prefix(100).compactMap { path -> CKRecord? in
                record(for: path, zone: zone, root: root)
            }
            let deleting = deletes.dropFirst(batch).prefix(100).compactMap { path in
                zone.remote[path].map { CKRecord.ID(recordName: $0.recordName, zoneID: zone.folder.zoneID) }
            }
            guard !saving.isEmpty || !deleting.isEmpty else { continue }
            let (saved, deleted) = try await db.modifyRecords(saving: saving, deleting: deleting, savePolicy: .ifServerRecordUnchanged, atomically: false)
            for (_, result) in saved {
                guard let record = try? result.get(), let path = record[Field.path] as? String, let hash = record[Field.hash] as? String else { continue }
                zone.remote[path] = RemoteFile(recordName: record.recordID.recordName, hash: hash, system: Self.systemFields(of: record))
                zone.base[path] = hash
            }
            for (id, result) in deleted where (try? result.get()) != nil {
                if let path = zone.remote.first(where: { $0.value.recordName == id.recordName })?.key {
                    zone.remote[path] = nil
                    zone.base[path] = nil
                }
            }
        }
        return changed
    }

    private func record(for path: String, zone: ZoneState, root: URL) -> CKRecord? {
        let url = root.appending(path: path, directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let record = zone.remote[path].flatMap { Self.record(fromSystemFields: $0.system) }
            ?? CKRecord(recordType: Record.file, recordID: CKRecord.ID(recordName: Self.recordName(for: path), zoneID: zone.folder.zoneID))
        record[Field.path] = path
        record[Field.hash] = SyncEngine.sha256(data)
        record[Field.content] = CKAsset(fileURL: url)
        return record
    }

    private func apply(_ share: CKShare, to folder: inout SharedFolder) {
        let formatter = PersonNameComponentsFormatter()
        func name(_ participant: CKShare.Participant) -> String {
            participant.userIdentity.nameComponents.map { formatter.string(from: $0) }.flatMap { $0.isEmpty ? nil : $0 }
                ?? participant.userIdentity.lookupInfo?.emailAddress ?? "Someone"
        }
        folder.isShared = true
        folder.participants = share.participants.filter { $0.role != .owner && $0.acceptanceStatus != .removed }.map(name)
        folder.sharedBy = name(share.owner)
        folder.title = share[CKShare.SystemFieldKey.title] as? String ?? folder.title
        if folder.scope == .received { folder.readOnly = share.currentUserParticipant?.permission == .readOnly }
    }

    private func uniqueReceivedPath(for title: String, library: Library) -> String {
        let base = Self.receivedFolder + "/" + TextTools.sanitizedFileName(title)
        let taken = Set(state.zones.values.map(\.folder.path))
        var path = base, n = 2
        while taken.contains(path) { path = "\(base) \(n)"; n += 1 }
        return path
    }

    private func publish() {
        folders = state.zones.values.map(\.folder).filter { !$0.path.isEmpty }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func signature(of library: Library) -> Int {
        var hasher = Hasher()
        for file in library.files.values.sorted(by: { $0.path < $1.path }) {
            hasher.combine(file.path)
            hasher.combine(file.modified)
        }
        return hasher.finalize()
    }

    // MARK: State

    struct RemoteFile: Codable, Equatable {
        var recordName: String
        var hash: String
        var system: Data
    }

    struct ZoneState: Codable {
        var folder: SharedFolder
        var token: Data?
        var base: [String: String] = [:]
        var local: [String: SyncEngine.State.LocalFile] = [:]
        var remote: [String: RemoteFile] = [:]
    }

    struct State: Codable {
        var databaseTokens: [String: Data] = [:]
        var zones: [String: ZoneState] = [:]
    }

    private func load(for library: Library) {
        let url = Self.stateURL(root: library.root)
        guard url != stateURL else { return }
        stateURL = url
        state = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        shares = [:]
        publish()
    }

    private func save() {
        guard let stateURL, let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: stateURL, options: .atomic)
    }

    nonisolated static func stateURL(root: URL) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Cloud Sharing", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let key = SyncEngine.sha256(Data(root.standardizedFileURL.path.utf8)).prefix(24)
        return support.appending(path: "\(key).json")
    }

    nonisolated static func recordName(for path: String) -> String {
        "file-" + SyncEngine.sha256(Data(path.utf8)).prefix(40)
    }

    private static func token(from data: Data) -> CKServerChangeToken? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
    }

    private static func data(from token: CKServerChangeToken) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
    }

    private static func systemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    private static func record(fromSystemFields data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    private enum Record {
        static let notebook = "Notebook"
        static let notebookName = "notebook"
        static let file = "File"
    }

    private enum Field {
        static let title = "title"
        static let path = "path"
        static let hash = "hash"
        static let content = "content"
    }
}

enum CloudSharingError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        "Sharing needs a signed build with iCloud turned on."
    }
}

/// Hands the share sheet a folder's CloudKit share, creating it on first use.
struct SharedFolderItem: Transferable {
    let path: String
    let prepare: @Sendable () async throws -> CKShare
    let existing: CKShare?
    let container: CKContainer

    static var transferRepresentation: some TransferRepresentation {
        CKShareTransferRepresentation { item in
            if let share = item.existing { return .existing(share, container: item.container) }
            return .prepareShare(container: item.container) { try await item.prepare() }
        }
    }
}
