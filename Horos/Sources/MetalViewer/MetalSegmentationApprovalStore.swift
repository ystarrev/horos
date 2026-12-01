import AppKit
import CryptoKit
import Darwin
import Foundation
import simd

extension MetalStudyROI {
    var trainingReviewHalfExtentMM: Double {
        let displacement = zip(anchors, anchorBaselinePoints).map {
            simd_distance($0.0.vector, $0.1.vector)
        }.max() ?? 0
        let fieldBound = voxelField.map {
            $0.occupiedMaximumDistance(from: center.vector) + sqrt(3) * $0.spacingMM
        } ?? radiusMM
        return max(conservativeBoundingRadiusMM, fieldBound + displacement)
            + MetalSegmentationApprovalStore.reviewMarginMM
    }

    private var trainingContent: MetalStudyROI {
        var snapshot = self
        // Derived volume estimates complete asynchronously without editing the ROI.
        snapshot.volumeMM3 = 0
        snapshot.modifiedAt = Date(timeIntervalSince1970: 0)
        return snapshot
    }

    func hasSameTrainingContent(as other: MetalStudyROI) -> Bool {
        trainingContent == other.trainingContent
    }

    func trainingFingerprint() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return MetalSegmentationApprovalStore.digest(try encoder.encode(trainingContent))
    }
}

/// Explicit training exports only. Never called from the clinical autosave path.
/// Public operations and publication run on main; image copying/rasterization do not.
final class MetalSegmentationApprovalStore: @unchecked Sendable {
    static let shared = MetalSegmentationApprovalStore()
    static let didChangeNotification = Notification.Name("HorosSegmentationApprovalsDidChange")
    static let reviewMarginMM = 10.0
    private static let directoryPreference = "HorosSegmentationTrainingDirectory"

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    struct SourceReference: Equatable, Sendable {
        let path: String
        let frameIndex: Int
        let revisionKey: String

        var isCurrent: Bool {
            SwiftDICOMFileRevision(contentsOfFile: path)?.cacheKey == revisionKey
        }
    }

    struct Request: Sendable {
        let roi: MetalStudyROI
        let corrections: [MetalStudyROI]
        let sources: [SourceReference]
        let reviewerID: String
        let cohort: String
        let labelDefinition: String
        let permissionConfirmed: Bool
        let complete3DReviewConfirmed: Bool
        let sourceSeriesCompleteConfirmed: Bool
    }

    struct Artifact: Codable {
        let path: String
        let sha256: String
    }

    struct Receipt: Codable {
        let schema: String
        let identifier: UUID
        let scope: String
        let supersedes: UUID?
        let roiIdentifier: UUID
        let roiName: String
        let committedAt: Double
        let roiFingerprint: String
        let patientGroup: String
        let reviewerID: String
        let cohort: String
        let labelDefinition: String
        let reviewMarginMM: Double
        let permissionConfirmed: Bool
        let complete3DReviewConfirmed: Bool
        let sourceSeriesCompleteConfirmed: Bool
        let sourceFrameCount: Int
        let foregroundVoxelCount: Int
        let reviewedVoxelCount: Int
        let correctionHistory: String
        let modelProvenance: String
        let artifacts: [Artifact]
    }

    private struct Repository: Codable {
        let schema: String
        let identifier: UUID
        let patientSalt: String
    }

    private struct Withdrawal: Codable {
        let schema: String
        let approvalID: UUID
        let withdrawnAt: Double
        let reviewerID: String
        let reason: String
    }

    private struct Frame: Codable {
        let sourceFile: String
        let sourceSHA256: String
        let sopInstanceUID: String
        let frameIndex: Int
        let studyInstanceUID: String
        let seriesInstanceUID: String
        let frameOfReferenceUID: String
        let rows: Int
        let columns: Int
        let originLPS: [Double]
        let rowDirection: [Double]
        let columnDirection: [Double]
        let spacingXYMM: [Double]
        let modality: String
    }

    private struct GeometryManifest: Encodable {
        let schema = "horos.seedseg.source-frames.v1"
        let coordinateSystem = "DICOM patient LPS mm; voxel centres"
        let arrayLayout = "frame,row,column; column fastest; frames sorted by physical position"
        let frameIndexConvention = "zero-based DICOM frame indices"
        let labelSchema = ["0": "background", "1": "selected lesion"]
        let reviewedRegion = "axis-aligned patient-LPS cube; outside reviewed.uint8.raw is unknown"
        let reviewMinimumLPS: [Double]
        let reviewMaximumLPS: [Double]
        let frames: [Frame]
    }

    private struct Prepared {
        let directory: URL
        let patientGroup: String
        let artifacts: [Artifact]
        let foreground: Int
        let reviewed: Int
    }

    private(set) var rootURL: URL?
    private(set) var isExporting = false
    private(set) var repositoryError: String?
    private var repository: Repository?
    private var receipts: [Receipt] = []
    private var withdrawn = Set<UUID>()
    private var statusCache: [UUID: (MetalStudyROI, String)] = [:]
    private var repositoryLock: Int32 = -1
    private let queue = DispatchQueue(label: "org.horosproject.horos.roi-training-export", qos: .utility)

    private init() {
        if let path = UserDefaults.standard.string(forKey: Self.directoryPreference) {
            rootURL = URL(fileURLWithPath: path, isDirectory: true)
            do { try loadRepository() }
            catch { repositoryError = "The training repository could not be read. Reselect its folder." }
        }
    }

    deinit {
        if repositoryLock >= 0 { Darwin.close(repositoryLock) }
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func scope(for roi: MetalStudyROI) -> String {
        digest(Data("\(roi.studyInstanceUID)|\(roi.sourceSeriesIdentifier)|\(roi.id.uuidString)".utf8))
    }

    private func latest(for roi: MetalStudyROI) -> Receipt? {
        let scope = Self.scope(for: roi)
        return receipts.last { $0.scope == scope }
    }

    func status(for roi: MetalStudyROI?) -> String {
        if let repositoryError { return repositoryError }
        if isExporting { return "Saving training approval..." }
        guard let roi, let latest = latest(for: roi) else { return "Not approved for training" }
        if withdrawn.contains(latest.identifier) { return "Training approval withdrawn" }
        let fingerprint: String
        if let cached = statusCache[roi.id], roi.hasSameTrainingContent(as: cached.0) {
            fingerprint = cached.1
        } else {
            fingerprint = (try? roi.trainingFingerprint()) ?? ""
            if statusCache.count >= 16 { statusCache.removeAll() }
            statusCache[roi.id] = (roi, fingerprint)
        }
        return fingerprint == latest.roiFingerprint
            ? "ROI matches saved training approval"
            : "ROI changed since training approval"
    }

    func canWithdraw(for roi: MetalStudyROI?) -> Bool {
        !isExporting && repositoryError == nil && !withdrawalChoices(preferredROI: roi).isEmpty
    }

    func withdrawalChoices(preferredROI: MetalStudyROI?) -> [Receipt] {
        let preferred = preferredROI.flatMap { latest(for: $0)?.identifier }
        let available = receipts.reversed().filter { !withdrawn.contains($0.identifier) }
        return available.filter { $0.identifier == preferred } + available.filter { $0.identifier != preferred }
    }

    func configure(parentDirectory: URL) throws {
        precondition(Thread.isMainThread)
        guard !isExporting else { throw Failure(message: "Wait for the current training export.") }
        let previousRoot = rootURL
        rootURL = parentDirectory.appendingPathComponent("HorosROITraining", isDirectory: true)
        do {
            guard let rootURL else { return }
            try Self.requireOutsideGit(rootURL)
            try Self.privateDirectory(rootURL)
            let marker = rootURL.appendingPathComponent("repository.json")
            if !FileManager.default.fileExists(atPath: marker.path) {
                var initializationLock: Int32 = -1
                defer { if initializationLock >= 0 { Darwin.close(initializationLock) } }
                if repositoryLock < 0 || previousRoot?.path != rootURL.path {
                    initializationLock = Darwin.open(rootURL.appendingPathComponent(".repository.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
                    guard initializationLock >= 0,
                          flock(initializationLock, LOCK_EX | LOCK_NB) == 0 else {
                        throw Failure(message: "Another process is initializing the training repository.")
                    }
                }
                let contents = try FileManager.default.contentsOfDirectory(atPath: rootURL.path)
                guard contents.allSatisfy({ $0 == ".repository.lock" || $0.hasPrefix(".repository-pending-") }) else {
                    throw Failure(message: "This is not an empty training repository.")
                }
                let repository = Repository(
                    schema: "horos.seedseg.repository.v1", identifier: UUID(),
                    patientSalt: UUID().uuidString + UUID().uuidString
                )
                let pending = rootURL.appendingPathComponent(".repository-pending-" + UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: pending) }
                try Self.write(try Self.encoder().encode(repository), to: pending)
                try Self.atomicPublish(pending, to: marker)
                try Self.synchronizeDirectory(rootURL)
            }
            try loadRepository()
            repositoryError = nil
            UserDefaults.standard.set(rootURL.path, forKey: Self.directoryPreference)
        } catch {
            rootURL = previousRoot
            // Reload the previous repository, not a partially selected location.
            do { try loadRepository() } catch { repositoryError = "The training repository could not be read." }
            throw error
        }
        notifyChanged()
    }

    private func loadRepository() throws {
        if repositoryLock >= 0 { Darwin.close(repositoryLock); repositoryLock = -1 }
        receipts = []
        withdrawn = []
        repository = nil
        guard let rootURL else { return }
        try Self.requireOutsideGit(rootURL)
        let decoder = JSONDecoder()
        let marker = try Data(contentsOf: rootURL.appendingPathComponent("repository.json"))
        let loaded = try decoder.decode(Repository.self, from: marker)
        guard loaded.schema == "horos.seedseg.repository.v1", !loaded.patientSalt.isEmpty else {
            throw Failure(message: "Unsupported training repository.")
        }
        try Self.privateDirectory(rootURL)
        let lock = Darwin.open(rootURL.appendingPathComponent(".repository.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw Failure(message: "Could not lock the training repository.") }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(lock)
            throw Failure(message: "The training repository is already open in another process.")
        }
        repositoryLock = lock
        for name in ["approvals", "withdrawals", ".pending"] {
            try Self.privateDirectory(rootURL.appendingPathComponent(name, isDirectory: true))
        }
        let approvals = rootURL.appendingPathComponent("approvals", isDirectory: true)
        for url in try FileManager.default.contentsOfDirectory(at: approvals, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let receipt = try decoder.decode(Receipt.self, from: Data(contentsOf: url.appendingPathComponent("approval.json")))
            guard receipt.schema == "horos.seedseg.approval.v1",
                  url.lastPathComponent == receipt.identifier.uuidString else {
                throw Failure(message: "Invalid approval record.")
            }
            receipts.append(receipt)
        }
        receipts.sort {
            if $0.committedAt == $1.committedAt { return $0.identifier.uuidString < $1.identifier.uuidString }
            return $0.committedAt < $1.committedAt
        }
        let withdrawals = rootURL.appendingPathComponent("withdrawals", isDirectory: true)
        for url in try FileManager.default.contentsOfDirectory(at: withdrawals, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let record = try decoder.decode(Withdrawal.self, from: Data(contentsOf: url))
            guard record.schema == "horos.seedseg.withdrawal.v1" else {
                throw Failure(message: "Invalid withdrawal record.")
            }
            withdrawn.insert(record.approvalID)
        }
        repository = loaded
    }

    func approve(
        _ request: Request,
        isStillCurrent: @escaping () -> Bool,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        precondition(Thread.isMainThread)
        guard !isExporting, repositoryError == nil, let rootURL, let repository else {
            completion(.failure(Failure(message: "Select an available training repository first.")))
            return
        }
        guard !request.reviewerID.isEmpty, !request.cohort.isEmpty, !request.labelDefinition.isEmpty,
              request.sources.count >= 2, request.permissionConfirmed,
              request.complete3DReviewConfirmed, request.sourceSeriesCompleteConfirmed else {
            completion(.failure(Failure(message: "Reviewer, cohort, label definition, and a complete 3D source series are required.")))
            return
        }
        isExporting = true
        notifyChanged()
        queue.async { [self] in
            let prepared: Result<Prepared, Error>
            do { prepared = .success(try Self.prepare(request, root: rootURL, repository: repository)) }
            catch { prepared = .failure(error) }
            DispatchQueue.main.async { [self] in
                defer {
                    isExporting = false
                    notifyChanged()
                }
                do {
                    let export = try prepared.get()
                    // The only main-thread I/O is final metadata + atomic publication.
                    // No event-loop turn separates the live-ROI check from publication.
                    do {
                        guard isStillCurrent(), request.sources.allSatisfy(\.isCurrent) else {
                            throw Failure(message: "The ROI or source images changed during export. Review and approve again.")
                        }
                        let identifier = UUID()
                        let receipt = Receipt(
                            schema: "horos.seedseg.approval.v1", identifier: identifier,
                            scope: Self.scope(for: request.roi), supersedes: latest(for: request.roi)?.identifier,
                            roiIdentifier: request.roi.id, roiName: request.roi.name,
                            committedAt: Date().timeIntervalSince1970,
                            roiFingerprint: try request.roi.trainingFingerprint(),
                            patientGroup: export.patientGroup, reviewerID: request.reviewerID,
                            cohort: request.cohort, labelDefinition: request.labelDefinition,
                            reviewMarginMM: Self.reviewMarginMM, permissionConfirmed: true,
                            complete3DReviewConfirmed: true, sourceSeriesCompleteConfirmed: true,
                            sourceFrameCount: request.sources.count, foregroundVoxelCount: export.foreground,
                            reviewedVoxelCount: export.reviewed,
                            correctionHistory: "Bounded effective session undo snapshots; not a complete prompt log.",
                            modelProvenance: "No neural-network provenance is inferred; see ROI authoring snapshots.",
                            artifacts: export.artifacts
                        )
                        try Self.write(try Self.encoder().encode(receipt), to: export.directory.appendingPathComponent("approval.json"))
                        try Self.synchronizeDirectory(export.directory)
                        let destination = rootURL.appendingPathComponent("approvals").appendingPathComponent(identifier.uuidString)
                        try Self.atomicPublish(export.directory, to: destination)
                        // Once renamed, an approval exists even if directory syncing fails.
                        // Fail closed until the repository is reloaded in that case.
                        do { try Self.synchronizeDirectory(destination.deletingLastPathComponent()) }
                        catch {
                            repositoryError = "Approval publication needs verification. Reselect the training repository."
                            throw error
                        }
                        receipts.append(receipt)
                        completion(.success(destination))
                    } catch {
                        try? FileManager.default.removeItem(at: export.directory)
                        throw error
                    }
                } catch {
                    // Do not leak source paths or patient identifiers through error logs.
                    completion(.failure(Failure(message: (error as? Failure)?.message
                        ?? "Training approval could not be saved. Check repository access and free space. The clinical ROI is unchanged.")))
                }
            }
        }
    }

    func withdraw(approvalID: UUID, reviewerID: String, reason: String) throws {
        precondition(Thread.isMainThread)
        guard !isExporting, repositoryError == nil, let rootURL,
              let record = receipts.first(where: { $0.identifier == approvalID }),
              !withdrawn.contains(record.identifier),
              !reviewerID.isEmpty, !reason.isEmpty else {
            throw Failure(message: "An active saved approval, reviewer, and withdrawal reason are required.")
        }
        let withdrawal = Withdrawal(
            schema: "horos.seedseg.withdrawal.v1", approvalID: record.identifier,
            withdrawnAt: Date().timeIntervalSince1970, reviewerID: reviewerID, reason: reason
        )
        let directory = rootURL.appendingPathComponent("withdrawals")
        let pending = directory.appendingPathComponent(".pending-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: pending) }
        try Self.write(try Self.encoder().encode(withdrawal), to: pending)
        try Self.atomicPublish(pending, to: directory.appendingPathComponent(UUID().uuidString + ".json"))
        withdrawn.insert(record.identifier)
        do { try Self.synchronizeDirectory(directory) }
        catch {
            repositoryError = "Withdrawal publication needs verification. Reselect the training repository."
            notifyChanged()
            throw error
        }
        notifyChanged()
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private static func privateDirectory(_ url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            let attributes = try fm.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw Failure(message: "Training repository paths must be real directories, not symbolic links.")
            }
        } else {
            try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private static func requireOutsideGit(_ url: URL) throws {
        var ancestor = url.resolvingSymlinksInPath().standardizedFileURL
        while true {
            if FileManager.default.fileExists(atPath: ancestor.appendingPathComponent(".git").path) {
                throw Failure(message: "Patient training data must be stored outside Git checkouts and worktrees.")
            }
            let parent = ancestor.deletingLastPathComponent()
            if parent.path == ancestor.path { break }
            ancestor = parent
        }
    }

    private static func write(_ data: Data, to url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw Failure(message: "Could not create a private training artifact.")
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
        try handle.synchronize()
    }

    private static func atomicPublish(_ pending: URL, to destination: URL) throws {
        // Unlike a general move, rename fails across filesystems instead of
        // exposing a partially copied approval directory.
        guard !FileManager.default.fileExists(atPath: destination.path),
              Darwin.rename(pending.path, destination.path) == 0 else {
            throw Failure(message: "Could not atomically publish the training record.")
        }
    }

    private static func fileDigest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func synchronizeDirectory(_ url: URL) throws {
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw Failure(message: "Could not open a training directory for synchronization.") }
        defer { Darwin.close(descriptor) }
        guard Darwin.fsync(descriptor) == 0 else { throw Failure(message: "Could not synchronize a training directory.") }
    }

    private static func prepare(_ request: Request, root: URL, repository: Repository) throws -> Prepared {
        let fm = FileManager.default
        let directory = root.appendingPathComponent(".pending").appendingPathComponent(UUID().uuidString, isDirectory: true)
        try privateDirectory(directory)
        var finished = false
        defer { if !finished { try? fm.removeItem(at: directory) } }
        try privateDirectory(directory.appendingPathComponent("sources", isDirectory: true))
        var artifacts: [Artifact] = []
        func save(_ data: Data, path: String) throws {
            try write(data, to: directory.appendingPathComponent(path))
            artifacts.append(Artifact(path: path, sha256: digest(data)))
        }
        let encoder = Self.encoder()
        try save(try encoder.encode(request.roi), path: "roi.json")
        try save(try encoder.encode(request.corrections), path: "correction-history.json")

        var copied: [String: (String, String)] = [:]
        var frames: [(Frame, SwiftDICOMFrameGeometryAttributes)] = []
        var patientIdentity: String?
        var sourceStudy: String?
        var sourceSeries: String?
        var sourceModality: String?
        var usedFrames = Set<String>()
        var lastReader: SwiftDICOMReader?
        for source in request.sources {
            guard source.isCurrent else { throw Failure(message: "A source image changed. Reload the series before approval.") }
            let relative: String
            let checksum: String
            if let cached = copied[source.path] {
                relative = cached.0
                checksum = cached.1
            } else {
                relative = String(format: "sources/%06ld.dcm", copied.count)
                let url = directory.appendingPathComponent(relative)
                try fm.copyItem(at: URL(fileURLWithPath: source.path), to: url)
                let attributes = try fm.attributesOfItem(atPath: url.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular else {
                    throw Failure(message: "Source images must be regular files, not symbolic links.")
                }
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                let copiedHandle = try FileHandle(forWritingTo: url)
                do { try copiedHandle.synchronize(); try copiedHandle.close() }
                catch { try? copiedHandle.close(); throw error }
                checksum = try fileDigest(url)
                guard source.isCurrent else { throw Failure(message: "A source image changed during copying.") }
                copied[source.path] = (relative, checksum)
                artifacts.append(Artifact(path: relative, sha256: checksum))
            }
            // Read metadata from the immutable copy, never from live DCMPix objects.
            let copiedPath = directory.appendingPathComponent(relative).path
            let reader: SwiftDICOMReader
            if let cached = lastReader, cached.sourcePath == copiedPath {
                reader = cached
            } else {
                reader = try SwiftDICOMReader(contentsOfFile: copiedPath, metadataForExternalDecoder: true)
                lastReader = reader
            }
            guard reader.hasPixelData, reader.integerValue(forTag: "0028,0002") == 1,
                  let rows = reader.integerValue(forTag: "0028,0010"), rows > 0,
                  let columns = reader.integerValue(forTag: "0028,0011"), columns > 0,
                  rows <= 16_384, columns <= 16_384, rows * columns <= 16_777_216,
                  let geometry = reader.frameGeometryAttributes(at: source.frameIndex, requiringExplicitGeometry: true),
                  let sop = reader.firstStringValue(forTag: "0008,0018"), !sop.isEmpty,
                  let study = reader.firstStringValue(forTag: "0020,000D"), !study.isEmpty,
                  let series = reader.firstStringValue(forTag: "0020,000E"), !series.isEmpty,
                  let frameOfReference = reader.firstStringValue(forTag: "0020,0052"),
                  !frameOfReference.isEmpty,
                  frameOfReference == request.roi.frameOfReferenceUID,
                  let patientID = reader.firstStringValue(forTag: "0010,0020"), !patientID.isEmpty,
                  let modality = reader.firstStringValue(forTag: "0008,0060"), !modality.isEmpty,
                  study == request.roi.studyInstanceUID else {
                throw Failure(message: "Training requires monochrome source images with explicit patient identity, source identifiers, and valid per-frame geometry matching the ROI.")
            }
            let identity = (reader.firstStringValue(forTag: "0010,0021") ?? "") + "|" + patientID
            guard (patientIdentity == nil || patientIdentity == identity),
                  (sourceStudy == nil || sourceStudy == study), (sourceSeries == nil || sourceSeries == series),
                  (sourceModality == nil || sourceModality == modality),
                  usedFrames.insert("\(sop)#\(source.frameIndex)").inserted else {
                throw Failure(message: "The training source contains mixed or duplicate patient/series frames.")
            }
            patientIdentity = identity
            sourceStudy = study
            sourceSeries = series
            sourceModality = modality
            func values(_ vector: SIMD3<Double>) -> [Double] { [vector.x, vector.y, vector.z] }
            frames.append((Frame(
                sourceFile: relative, sourceSHA256: checksum, sopInstanceUID: sop, frameIndex: source.frameIndex,
                studyInstanceUID: study, seriesInstanceUID: series, frameOfReferenceUID: frameOfReference,
                rows: rows, columns: columns, originLPS: values(geometry.origin),
                rowDirection: values(geometry.row), columnDirection: values(geometry.column),
                spacingXYMM: [geometry.spacingX, geometry.spacingY], modality: modality
            ), geometry))
        }
        guard let first = frames.first, let patientIdentity else { throw Failure(message: "No source frames.") }
        let normal = simd_cross(first.1.row, first.1.column)
        for (frame, geometry) in frames {
            guard frame.rows == first.0.rows, frame.columns == first.0.columns,
                  simd_length(geometry.row - first.1.row) < 0.001,
                  simd_length(geometry.column - first.1.column) < 0.001 else {
                throw Failure(message: "The source must be one spatial stack with consistent rows, columns, and orientation.")
            }
        }
        frames.sort { simd_dot($0.1.origin, normal) < simd_dot($1.1.origin, normal) }
        for index in 1..<frames.count {
            guard simd_dot(frames[index].1.origin - frames[index - 1].1.origin, normal) > 0.0001 else {
                throw Failure(message: "The source contains repeated planes or multiple time points. Select one 3D stack.")
            }
        }
        let halfExtent = request.roi.trainingReviewHalfExtentMM
        let center = request.roi.center.vector
        guard halfExtent.isFinite, halfExtent > reviewMarginMM, halfExtent <= 1_000,
              [center.x, center.y, center.z].allSatisfy(\.isFinite) else {
            throw Failure(message: "The ROI has invalid training bounds.")
        }
        let minimum = center - SIMD3<Double>(repeating: halfExtent)
        let maximum = center + SIMD3<Double>(repeating: halfExtent)
        let labelsURL = directory.appendingPathComponent("labels.uint8.raw")
        let reviewURL = directory.appendingPathComponent("reviewed.uint8.raw")
        try write(Data(), to: labelsURL)
        try write(Data(), to: reviewURL)
        let labels = try FileHandle(forWritingTo: labelsURL)
        let review = try FileHandle(forWritingTo: reviewURL)
        defer { try? labels.close(); try? review.close() }
        var foregroundCount = 0
        var reviewedCount = 0
        for (index, entry) in frames.enumerated() {
            let (frame, geometry) = entry
            var mask = [UInt8](repeating: 0, count: frame.rows * frame.columns)
            var known = mask
            for y in 0..<frame.rows {
                let rowOrigin = geometry.origin + geometry.column * (Double(y) * geometry.spacingY)
                for x in 0..<frame.columns {
                    let world = rowOrigin + geometry.row * (Double(x) * geometry.spacingX)
                    guard world.x >= minimum.x, world.x <= maximum.x,
                          world.y >= minimum.y, world.y <= maximum.y,
                          world.z >= minimum.z, world.z <= maximum.z else { continue }
                    let offset = y * frame.columns + x
                    known[offset] = 1
                    reviewedCount += 1
                    if request.roi.implicitValue(at: world) <= 0 {
                        let toReviewEdge = simd_min(world - minimum, maximum - world)
                        guard min(toReviewEdge.x, toReviewEdge.y, toReviewEdge.z)
                                > min(geometry.spacingX, geometry.spacingY) * 0.5 else {
                            throw Failure(message: "The lesion reaches the review-region boundary. Expand the reviewed ROI before approval.")
                        }
                        guard x > 0, x < frame.columns - 1, y > 0, y < frame.rows - 1,
                              index > 0, index < frames.count - 1 else {
                            throw Failure(message: "The lesion touches the source volume boundary. Complete the source/review before approving.")
                        }
                        mask[offset] = 1
                        foregroundCount += 1
                    }
                }
            }
            try labels.write(contentsOf: Data(mask))
            try review.write(contentsOf: Data(known))
        }
        guard foregroundCount > 0, reviewedCount > foregroundCount else {
            throw Failure(message: "The source-grid mask must contain both lesion and reviewed surrounding background.")
        }
        try labels.synchronize()
        try review.synchronize()
        artifacts.append(Artifact(path: "labels.uint8.raw", sha256: try fileDigest(labelsURL)))
        artifacts.append(Artifact(path: "reviewed.uint8.raw", sha256: try fileDigest(reviewURL)))
        let geometryManifest = GeometryManifest(
            reviewMinimumLPS: [minimum.x, minimum.y, minimum.z],
            reviewMaximumLPS: [maximum.x, maximum.y, maximum.z], frames: frames.map(\.0)
        )
        try save(try encoder.encode(geometryManifest), path: "geometry.json")
        guard request.sources.allSatisfy(\.isCurrent) else { throw Failure(message: "Source images changed during export.") }
        try synchronizeDirectory(directory.appendingPathComponent("sources"))
        try synchronizeDirectory(directory)
        finished = true
        return Prepared(
            directory: directory,
            patientGroup: digest(Data("\(repository.patientSalt)|\(patientIdentity)".utf8)),
            artifacts: artifacts, foreground: foregroundCount, reviewed: reviewedCount
        )
    }
}
