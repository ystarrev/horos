// Stand-ins only for the Objective-C DICOM boundary. The index, record decoder,
// query matcher and SQLite storage are the application sources.
enum DicomStudy {
    static func soundex(_ value: String) -> String { value }
}

enum StructuredReportSupport {
    static var reads = 0
    static func surgicalProcedureSeriesDescription() -> String { "Surgery" }
    static func surgicalProcedureStudyDescription() -> String { "Surgical Procedure" }
    static func surgicalProcedureRecordDescriptors(studies: [Any]) -> [[String: Any]] { [] }
    static func surgicalProcedureRecordDescriptors(databaseBasePath: String) -> [[String: Any]] { [] }
    static func surgicalProcedureSources(studies: [Any]) -> [[String: Any]] {
        studies.compactMap { item in
            guard let study = item as? NSManagedObject, let path = study.value(forKey: "path") as? String else { return nil }
            return ["objectID": study.objectID, "studyXID": "test", "path": path, "sopInstanceUID": "1.2.3"]
        }
    }
    static func surgicalProcedureRecordJSON(forPath path: String) -> String? {
        reads += 1
        return try? String(contentsOfFile: path, encoding: .utf8)
    }
}

func fixtureContext() throws -> NSManagedObjectContext {
    func entity(_ name: String, _ fields: [String]) -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = name
        entity.managedObjectClassName = "NSManagedObject"
        entity.properties = fields.map { key in
            let a = NSAttributeDescription()
            a.name = key
            a.attributeType = key == "dateOfBirth" ? .dateAttributeType : .stringAttributeType
            a.isOptional = true
            return a
        }
        return entity
    }
    let study = entity("Study", ["patientID", "patientUID", "dateOfBirth", "name", "studyName", "modality", "path"])
    let series = entity("Series", ["name", "seriesDescription"])
    let many = NSRelationshipDescription(), one = NSRelationshipDescription()
    many.name = "series"
    many.destinationEntity = series
    many.maxCount = 0
    one.name = "study"
    one.destinationEntity = study
    one.maxCount = 1
    many.inverseRelationship = one
    one.inverseRelationship = many
    study.properties.append(many)
    series.properties.append(one)
    let model = NSManagedObjectModel()
    model.entities = [study, series]
    let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
    try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil,
                                       at: URL(fileURLWithPath: "/dev/null"), options: nil)
    let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
    context.persistentStoreCoordinator = coordinator
    return context
}

func exerciseIndex() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = directory.appendingPathComponent("SurgeryIndex.sqlite")
    let context = try fixtureContext()
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    func add(_ patient: String, _ uid: String, path: String? = nil) -> NSManagedObject {
        let study = NSEntityDescription.insertNewObject(forEntityName: "Study", into: context)
        study.setValue(patient, forKey: "patientID")
        study.setValue(uid, forKey: "patientUID")
        study.setValue("Example", forKey: "name")
        study.setValue(path, forKey: "path")
        study.setValue(path == nil ? "MR" : "SR", forKey: "modality")
        study.setValue(path == nil ? "Image" : "Surgical Procedure", forKey: "studyName")
        let series = NSEntityDescription.insertNewObject(forEntityName: "Series", into: context)
        series.setValue(study, forKey: "study")
        series.setValue(path == nil ? "Image" : "Surgery", forKey: "name")
        return study
    }
    func write(_ id: String, operation: String) throws -> String {
        let path = directory.appendingPathComponent(id)
        let record = SurgicalProcedureRecord(eventID: id, patientKey: id, procedureDate: date,
            sourcePatientName: "", sourcePatientID: "", matchedPatientName: "Example", matchedPatientID: id,
            matchedPatientUID: "example", matchedBirthDate: date, anchorStudyInstanceUID: "study",
            operation: operation, normalizedOperation: operation, diagnosis: "Meningioma", results: "",
            optics: "", assistants: "", sourceFile: "", sourceRow: 1, sourceFingerprint: "",
            importedAt: date, updatedAt: date)
        try SurgicalProcedureRecordCoding.encode(record).write(to: path, atomically: true, encoding: .utf8)
        return path.path
    }
    func load(_ persistent: Bool = true) -> SurgicalProcedureIndex {
        SurgicalProcedureIndex.load(context: context, directory: persistent ? directory.path : nil,
                                    request: Progress(totalUnitCount: 1))!
    }
    let first = add("A", "Current-01")
    let _ = add("A", "Legacy-01")
    let _ = add("B", "Legacy-01")
    try context.save()
    _ = load()
    precondition(!FileManager.default.fileExists(atPath: cache.path))
    let procedure = add("B", "Shared-01", path: try write("op1", operation: "Endoscopic"))
    procedure.setValue("Different description", forKey: "studyName")
    let otherPath = try write("op2", operation: "Unrelated")
    let other = add("C", "Shared-01", path: otherPath)
    try context.save()
    func linked(_ index: SurgicalProcedureIndex) -> [SurgicalProcedureEvent] {
        index.linkedEvents(forStudyIDs: [first.objectID]) { row in
            NSPredicate(format: "patientID == %@ OR patientUID BEGINSWITH[cd] %@",
                        row["patientID"] as! String, row["patientUID"] as! String)
        }
    }
    precondition(linked(load(false)).map(\.identifier) == ["op1"])
    precondition(!FileManager.default.fileExists(atPath: cache.path))
    StructuredReportSupport.reads = 0
    let initial = load()
    precondition(StructuredReportSupport.reads == 2 && FileManager.default.fileExists(atPath: cache.path))
    precondition(initial.events(forStudyIDs: [procedure.objectID]).count == 1)
    let second = load()
    precondition(linked(second).map(\.identifier) == ["op1"] && StructuredReportSupport.reads == 2)
    precondition(SurgicalProcedureTimelineStore.events(linked(second), matchingWords: "endosc meningioma").count == 1)
    _ = try write("op1", operation: "Revised")
    precondition(linked(load()).first?.operation == "Revised" && StructuredReportSupport.reads == 3)
    context.delete(procedure)
    try context.save()
    precondition(linked(load()).isEmpty && StructuredReportSupport.reads == 3)
    try FileManager.default.removeItem(at: cache)
    precondition(linked(load()).isEmpty && StructuredReportSupport.reads == 4)
    context.delete(other)
    try context.save()
    _ = load()
    let restored = add("C", "Shared-01", path: otherPath)
    try context.save()
    precondition(load().events(forStudyIDs: [restored.objectID]).count == 1 && StructuredReportSupport.reads == 5)
    try FileManager.default.removeItem(atPath: otherPath)
    precondition(load().events(forStudyIDs: [restored.objectID]).isEmpty)
    print("Surgery index fixtures passed")
}

try exerciseIndex()
