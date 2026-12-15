import CoreData
import Foundation
import SQLite3

// A disposable sidecar, never a new version of the Horos Core Data store.
// Only the indexer opens it. Import verification always reads the original SR.
private final class SurgeryIndexStore {
    static let filename = "SurgeryIndex.sqlite"

    struct Entry: Equatable {
        let stamp: String
        let json: String
    }

    private let db: OpaquePointer
    private enum Failure: Error { case storage }

    init(directory: String) throws {
        // SQLITE_OPEN_NOFOLLOW checks parent directories as well as the file.
        guard let resolved = realpath(directory, nil) else { throw Failure.storage }
        defer { free(resolved) }
        let path = String(cString: resolved) + "/" + Self.filename
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        if fd >= 0 { close(fd) }
        else if errno != EEXIST { throw Failure.storage }

        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let handle else {
            sqlite3_close(handle)
            throw Failure.storage
        }
        db = handle
        sqlite3_busy_timeout(db, 500)
        try execute("""
            CREATE TABLE IF NOT EXISTS surgery (
                path TEXT PRIMARY KEY, stamp TEXT NOT NULL, record TEXT NOT NULL
            ) WITHOUT ROWID
            """)
    }

    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.storage }
    }

    private func statement(_ sql: String) throws -> OpaquePointer {
        var result: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &result, nil) == SQLITE_OK, let result else {
            throw Failure.storage
        }
        return result
    }

    func entries() throws -> [String: Entry] {
        let query = try statement("SELECT path, stamp, record FROM surgery")
        defer { sqlite3_finalize(query) }
        var result: [String: Entry] = [:]
        while true {
            let step = sqlite3_step(query)
            if step == SQLITE_DONE { return result }
            guard step == SQLITE_ROW, let path = sqlite3_column_text(query, 0),
                  let stamp = sqlite3_column_text(query, 1), let json = sqlite3_column_text(query, 2)
            else { throw Failure.storage }
            result[String(cString: path)] = Entry(stamp: String(cString: stamp), json: String(cString: json))
        }
    }

    func reconcile(previous: [String: Entry], current: [String: Entry], request: Progress) throws {
        guard previous != current else { return }
        let write = try statement("INSERT OR REPLACE INTO surgery(path,stamp,record) VALUES(?,?,?)")
        defer { sqlite3_finalize(write) }
        let remove = try statement("DELETE FROM surgery WHERE path = ?")
        defer { sqlite3_finalize(remove) }
        func run(_ statement: OpaquePointer, _ values: [String]) throws {
            sqlite3_reset(statement)
            for (i, value) in values.enumerated() {
                let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                guard sqlite3_bind_text(statement, Int32(i + 1), value, -1, copy) == SQLITE_OK else {
                    throw Failure.storage
                }
            }
            guard sqlite3_step(statement) == SQLITE_DONE else { throw Failure.storage }
        }
        try execute("BEGIN IMMEDIATE")
        do {
            for (path, entry) in current where previous[path] != entry {
                try run(write, [path, entry.stamp, entry.json])
            }
            for path in previous.keys where current[path] == nil {
                try run(remove, [path])
            }
            guard !request.isCancelled else { throw CancellationError() }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}

@objc(SurgicalProcedureIndex)
final class SurgicalProcedureIndex: NSObject {
    private typealias ID = NSManagedObjectID
    private var events: [ID: [SurgicalProcedureEvent]] = [:]
    private var identities: [ID: NSDictionary] = [:]
    private var byPatientID: [String: [ID]] = [:]
    private var byBirthDay: [Date: [ID]] = [:]
    private var byUIDPrefix: [String: [ID]] = [:]
    private var calendar = Calendar(identifier: .gregorian)

    @objc(indexInContext:directory:request:)
    static func load(context: NSManagedObjectContext, directory: String?, request: Progress) -> SurgicalProcedureIndex? {
        let index = SurgicalProcedureIndex()
        do {
            let fetch = NSFetchRequest<NSManagedObject>(entityName: "Study")
            let name = StructuredReportSupport.surgicalProcedureSeriesDescription()
            fetch.predicate = NSPredicate(format: "ANY series.name ==[cd] %@ OR ANY series.seriesDescription ==[cd] %@", name, name)
            fetch.relationshipKeyPathsForPrefetching = ["series", "series.images"]
            let studies = try context.fetch(fetch)
            guard !request.isCancelled else { return nil }
            let sources = StructuredReportSupport.surgicalProcedureSources(studies: studies)
            try index.readSources(sources, directory: directory, request: request)
            if !index.events.isEmpty {
                try index.loadIdentities(context: context, request: request)
            }
            return request.isCancelled ? nil : index
        } catch {
            if !request.isCancelled { NSLog("Surgery index: unable to read the study list") }
            return nil
        }
    }

    private func readSources(_ sources: [[String: Any]], directory: String?, request: Progress) throws {
        var store: SurgeryIndexStore?
        var previous: [String: SurgeryIndexStore.Entry] = [:]
        if let directory, !directory.isEmpty {
            // Still prune an existing index after deletion of the last procedure.
            if sources.isEmpty && !FileManager.default.fileExists(atPath: directory + "/" + SurgeryIndexStore.filename) {
                return
            }
            do {
                store = try SurgeryIndexStore(directory: directory)
                previous = try store?.entries() ?? [:]
            } catch {
                store = nil
                NSLog("Surgery index: persistent cache unavailable; using memory only")
            }
        }
        var current: [String: SurgeryIndexStore.Entry] = [:]
        for var source in sources {
            guard !request.isCancelled else { throw CancellationError() }
            guard let objectID = source["objectID"] as? ID, let path = source["path"] as? String else { continue }
            // A readable SR without a reliable fingerprint is usable, but not cacheable.
            var stamp: String?
            if store != nil, let attributes = try? FileManager.default.attributesOfItem(atPath: path),
               let modified = attributes[.modificationDate] as? Date,
               let size = attributes[.size] as? NSNumber,
               let file = attributes[.systemFileNumber] as? NSNumber {
                let uids = ["studyInstanceUID", "seriesInstanceUID", "sopInstanceUID"].map { source[$0] as? String ?? "" }
                stamp = "\(file):\(size):\(modified.timeIntervalSinceReferenceDate.bitPattern):" + uids.joined(separator: ":")
                if let old = previous[path], old.stamp == stamp { source["recordJSON"] = old.json }
            }
            var descriptor = SurgicalProcedureSRDescriptor(dictionary: source)
            if descriptor == nil {
                source["recordJSON"] = StructuredReportSupport.surgicalProcedureRecordJSON(forPath: path)
                descriptor = SurgicalProcedureSRDescriptor(dictionary: source)
            }
            guard let descriptor, !descriptor.record.eventID.isEmpty else { continue }
            if let stamp { current[path] = .init(stamp: stamp, json: descriptor.recordJSON) }
            events[objectID, default: []].append(SurgicalProcedureEvent(descriptor: descriptor))
        }
        guard !request.isCancelled else { throw CancellationError() }
        do {
            try store?.reconcile(previous: previous, current: current, request: request)
        } catch {
            if !request.isCancelled { NSLog("Surgery index: could not save changes; using memory only") }
        }
    }

    // Only in memory: enough identity fields to follow historical patient IDs.
    // Keep the same raw values used when evaluating the store predicates.
    private func loadIdentities(context: NSManagedObjectContext, request: Progress) throws {
        let fetch = NSFetchRequest<NSDictionary>(entityName: "Study")
        fetch.resultType = .dictionaryResultType
        let id = NSExpressionDescription()
        id.name = "objectID"
        id.expression = NSExpression.expressionForEvaluatedObject()
        id.expressionResultType = .objectIDAttributeType
        fetch.propertiesToFetch = [id, "name", "patientID", "patientUID", "dateOfBirth", "modality", "studyName"]
        let surgery = NSPredicate(format: "modality ==[cd] %@ AND studyName ==[cd] %@",
                                  "SR", StructuredReportSupport.surgicalProcedureStudyDescription())
        let soundex = UserDefaults.standard.bool(forKey: "useSoundexForName")
        for row in try context.fetch(fetch) {
            guard !request.isCancelled else { throw CancellationError() }
            guard let key = row["objectID"] as? ID else { throw CocoaError(.coderInvalidValue) }
            // Core Data dictionary rows have a fixed key set, even after mutableCopy.
            let values: NSMutableDictionary = ["type": "Study", "name": row["name"] as? String ?? ""]
            values["patientID"] = row["patientID"] as? String
            values["patientUID"] = row["patientUID"] as? String
            values["dateOfBirth"] = row["dateOfBirth"] as? Date
            if events[key] != nil || surgery.evaluate(with: row) { values["terminal"] = true }
            if soundex, let name = row["name"] as? String {
                values["soundex"] = DicomStudy.soundex(name.replacingOccurrences(of: "^", with: " "))
            }
            identities[key] = values
            if let patient = row["patientID"] as? String, !patient.isEmpty {
                byPatientID[patient, default: []].append(key)
            }
            if let birth = row["dateOfBirth"] as? Date {
                byBirthDay[calendar.startOfDay(for: birth), default: []].append(key)
            }
            if let uid = row["patientUID"] as? String, !uid.isEmpty {
                byUIDPrefix[prefix(uid), default: []].append(key)
            }
        }
    }

    private func prefix(_ uid: String) -> String {
        String(uid.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).prefix(6))
    }

    // Buckets are only a candidate filter. Never link records on a bucket hit.
    private func candidates(for row: NSDictionary) -> Set<ID> {
        let uid = (row["patientUID"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let patient = (row["patientID"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let birth = row["dateOfBirth"] as? Date
        var ids = Set<ID>()
        if uid.utf16.count > 1 {
            let key = prefix(uid)
            if key.count < 6 { return Set(identities.keys) }
            ids.formUnion(byUIDPrefix[key] ?? [])
        } else if patient.isEmpty && birth == nil {
            return Set(identities.keys) // The browser can fall back to a name-only predicate.
        }
        if !patient.isEmpty { ids.formUnion(byPatientID[patient] ?? []) }
        if let birth { ids.formUnion(byBirthDay[calendar.startOfDay(for: birth)] ?? []) }
        return ids
    }

    @objc(eventsForStudyIDs:)
    func events(forStudyIDs ids: [NSManagedObjectID]) -> [SurgicalProcedureEvent] {
        ids.flatMap { events[$0] ?? [] }
    }

    @objc(linkedEventsForStudyIDs:matching:)
    func linkedEvents(forStudyIDs ids: [NSManagedObjectID], matching: (NSDictionary) -> NSPredicate?) -> [SurgicalProcedureEvent] {
        guard !events.isEmpty else { return [] }
        var pending = ids
        var visited = Set(ids)
        var processed = Set<String>()
        var surgeryIDs = Set<ID>()
        while let id = pending.popLast() {
            guard let row = identities[id], let predicate = matching(row),
                  processed.insert(predicate.predicateFormat).inserted else { continue }
            for candidate in candidates(for: row) {
                guard let other = identities[candidate], predicate.evaluate(with: other) else { continue }
                if events[candidate] != nil { surgeryIDs.insert(candidate) }
                if other["terminal"] == nil, visited.insert(candidate).inserted { pending.append(candidate) }
            }
        }
        return events(forStudyIDs: Array(surgeryIDs)).sorted { $0.date > $1.date }
    }
}
