import Foundation
import Photos
import IOKit.pwr_mgt
import Darwin

public enum WorkerRunner {
    public static func run(database url: URL) async -> Int32 {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return 2 }
        let helper = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let script: URL
        if Bundle.main.bundleIdentifier != nil, let resources = Bundle.main.resourceURL {
            script = resources.appendingPathComponent("people_index.py")
        } else {
            script = helper.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Resources/people_index.py")
        }
        let client = PeopleClient.isLegacyPythonAvailable && FileManager.default.isReadableFile(atPath: script.path)
            ? PeopleClient(executable: PeopleClient.legacyPython, script: script) : nil
        let outcome = await runAuthorized(database: url, client: client)
        await client?.stop()
        return outcome
    }

    private static func runAuthorized(database url: URL, client: PeopleClient?) async -> Int32 {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard let lease = WorkerLease(directory: url.deletingLastPathComponent()) else { return 4 }
            defer { withExtendedLifetime(lease) {} }
            let control = try Store(url: url)
            guard try control.scanEnabled() else { return 0 }
            let directory = url.deletingLastPathComponent()
            WorkerSupervisor.heartbeat(directory: directory, stage: "恢复任务")
            try control.recoverInterruptedTasks()
            try control.recoverAutomaticLocationWrites()
            try control.enqueuePendingRecognitionWrites()
            try control.enqueueCachedLocationWrites()
            try control.enqueueMissingLocationLookups()
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Run a user-requested photo scan")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            var power: IOPMAssertionID = 0
            let assertion = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                                        IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                        "Photo Atlas background processing" as CFString, &power)
            defer { if assertion == kIOReturnSuccess { IOPMAssertionRelease(power) } }
            let addressCache = try? PhotosLocationCache()
            let indexing = try IndexingEngine(url: url, lookup: { id in
                try await locationAndPeople(id: id, addressCache: addressCache, client: client)
            })
            let writing = try WriteEngine(url: url, read: { id in
                try await Task.detached(priority: .utility) { try PhotosAdapter.read(id: id) }.value
            }, writeAndReadBack: { id, before, description, keywords in
                try await Task.detached(priority: .utility) {
                    try PhotosAdapter.write(id: id, before: before, description: description, keywords: keywords)
                }.value
            }, readLocation: { id in
                do { return try await nativeLocation(id: id, addressCache: addressCache) }
                catch PreviewFailure.assetUnavailable { return LocationCandidates(status: .readError, keywords: []) }
            })
            let pulse = ScanPulse(directory: directory)
            try await withThrowingTaskGroup(of: Void.self) { group in
                // Two bounded preview requests let a slow iCloud image yield to the next one.
                for _ in 0..<2 {
                    let engine = try ProcessingEngine(url: url, preview: { id in
                        try await LocalPreview.requiredJPEG(id: id, size: 1536)
                    }, retryPreview: { id in
                        try await LocalPreview.requiredJPEG(id: id, size: 2048)
                    }, analyze: VisionRecognition.analyze)
                    group.addTask(priority: .utility) {
                        try await runQueue(database: url, kind: .ai, pulse: pulse, step: { await engine.runOne() })
                    }
                }
                group.addTask(priority: .utility) {
                    try await runQueue(database: url, kind: .gps, pulse: pulse, step: { await indexing.runOne() })
                }
                group.addTask(priority: .utility) {
                    try await runWrites(database: url, writing: writing, pulse: pulse)
                }
                while let _ = try await group.next() {}
            }
            try control.setScanEnabled(false)
            return 0
        } catch ResourceError.diskSpaceLow { return 5 }
        catch WorkerFailure.writeInterrupted { return 6 }
        catch { return 3 }
    }

    private enum WorkerFailure: Error { case writeInterrupted }

    private static func runQueue(database: URL, kind: TaskKind, pulse: ScanPulse,
                                 step: @Sendable () async -> WorkerStep) async throws {
        let control = try Store(url: database)
        while !Task.isCancelled, try control.scanEnabled() {
            try await pulse.checkCapacity()
            switch await step() {
            case .idle, .busy:
                guard try control.outstanding(kind: kind) > 0 else { return }
                try await Task.sleep(for: .seconds(1))
            case .unavailable: throw StoreError.invalidTransition
            case .completed, .skipped, .deferred: await pulse.progress()
            }
        }
    }

    static func runWrites(database: URL, writing: WriteEngine, pulse: ScanPulse) async throws {
        let control = try Store(url: database)
        var normalSteps = 0
        while !Task.isCancelled, try control.scanEnabled() {
            try await pulse.checkCapacity()
            if normalSteps >= 6 {
                normalSteps = 0
                // One readback at a time keeps old, slow verifications from blocking new work.
                _ = try await recordWriteStep(writing.runOneVerification(), pulse: pulse)
                if try await recordWriteStep(writing.runOneLocation(), pulse: pulse) { continue }
            }
            switch await writing.runOne() {
            case .completed, .skipped:
                normalSteps += 1
                await pulse.progress()
            case .unavailable: throw StoreError.invalidTransition
            case .deferred: throw WorkerFailure.writeInterrupted
            case .idle, .busy:
                if try await recordWriteStep(writing.runOneLocation(), pulse: pulse) {
                    normalSteps += 1
                    continue
                }
                if try await recordWriteStep(writing.runOneVerification(), pulse: pulse) { continue }
                if try control.outstanding(kind: .ai) == 0, try control.outstanding(kind: .gps) == 0,
                   try await !writing.hasOutstanding() { return }
                if try !control.hasRunningTasks() { await pulse.progress() }
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    private static func recordWriteStep(_ step: WorkerStep, pulse: ScanPulse) async throws -> Bool {
        switch step {
        case .completed, .skipped:
            await pulse.progress()
            return true
        case .unavailable: throw StoreError.invalidTransition
        case .deferred: throw WorkerFailure.writeInterrupted
        case .idle, .busy: return false
        }
    }

    private static func locationAndPeople(id: String, addressCache: PhotosLocationCache?, client: PeopleClient?) async throws -> PhotoIndexCandidates {
        let native = try await nativeLocation(id: id, addressCache: addressCache)
        let legacy = try? await client?.candidates(for: id)
        // The legacy lookup remains available for manually reviewed candidates.
        let location = native.status == .coordinatesNoLocalAddress && legacy?.location?.status == .localAddress
            ? legacy?.location ?? native : native
        return PhotoIndexCandidates(names: legacy?.names ?? [], location: location, recordsPeople: legacy != nil)
    }

    private static func nativeLocation(id: String, addressCache: PhotosLocationCache?) async throws -> LocationCandidates {
        struct GPS: Sendable { let latitude: Double; let longitude: Double }
        let gps = try await Task.detached(priority: .utility) {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
                  asset.localIdentifier == id else { throw PreviewFailure.assetUnavailable }
            guard let coordinates = asset.location?.coordinate else { return nil as GPS? }
            return GPS(latitude: coordinates.latitude, longitude: coordinates.longitude)
        }.value
        guard let gps else { return LocationCandidates(status: .noCoordinates, keywords: []) }
        guard (-90...90).contains(gps.latitude), (-180...180).contains(gps.longitude) else {
            return LocationCandidates(status: .invalidCoordinates, keywords: [])
        }
        return try await addressCache?.candidates(for: id, latitude: gps.latitude, longitude: gps.longitude)
            ?? LocationCandidates(status: .coordinatesNoLocalAddress, keywords: [])
    }
}

actor ScanPulse {
    let directory: URL
    private let clock = ContinuousClock()
    private var lastProgress: ContinuousClock.Instant?
    private var lastCapacityCheck: ContinuousClock.Instant?

    init(directory: URL) { self.directory = directory }

    func checkCapacity() throws {
        let now = clock.now
        if let lastCapacityCheck, now - lastCapacityCheck < .seconds(2) { return }
        try DiskSpace.read(at: directory).requireCapacity()
        lastCapacityCheck = now
    }

    func progress() {
        let now = clock.now
        if let lastProgress, now - lastProgress < .seconds(2) { return }
        WorkerSupervisor.heartbeat(directory: directory, stage: "识别、地点和写入")
        lastProgress = now
    }
}
