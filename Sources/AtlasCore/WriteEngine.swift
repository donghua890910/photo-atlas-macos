import Foundation

/// Writes only after a scan request or single-photo approval has saved original metadata.
public actor WriteEngine {
    private let store: Store
    private let read: @Sendable (String) async throws -> PhotoMetadata
    private let writeAndReadBack: @Sendable (String, PhotoMetadata, String, [String]) async throws -> PhotoMetadata
    private let clock: @Sendable () -> Int64
    private let readLocation: (@Sendable (String) async throws -> LocationCandidates)?
    private var running = false
    private var retryAfter: [String: Int64] = [:]
    private var locationRetryAfter: [String: Int64] = [:]
    private var interruptedWrites: ArraySlice<InterruptedWrite>?

    private enum InterruptedWrite {
        case recognition(String)
        case location(String)
    }

    public init(url: URL, read: @escaping @Sendable (String) async throws -> PhotoMetadata,
                write: @escaping @Sendable (String, PhotoMetadata, String, [String]) async throws -> Void,
                clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) }) throws {
        try self.init(url: url, read: read, writeAndReadBack: { id, snapshot, description, keywords in
            let before = try await read(id)
            guard before.id == id, before.description == snapshot.description,
                  before.keywords == snapshot.keywords else { throw StoreError.invalidTransition }
            try Task.checkCancellation()
            try await write(id, before, description, keywords)
            return try await read(id)
        }, clock: clock)
    }

    /// The adapter must compare current metadata against the approved snapshot before writing and return a fresh readback.
    public init(url: URL, read: @escaping @Sendable (String) async throws -> PhotoMetadata,
                writeAndReadBack: @escaping @Sendable (String, PhotoMetadata, String, [String]) async throws -> PhotoMetadata,
                readLocation: (@Sendable (String) async throws -> LocationCandidates)? = nil,
                clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) }) throws {
        store = try Store(url: url)
        self.read = read
        self.writeAndReadBack = writeAndReadBack
        self.readLocation = readLocation
        self.clock = clock
    }
    public func hasOutstanding() throws -> Bool {
        try store.hasPendingPhotoWrites() || store.hasPendingAutomaticLocationWrites()
    }

    func runOneVerification() async -> WorkerStep {
        guard !running else { return .busy }
        guard !Task.isCancelled else { return .idle }
        running = true
        defer { running = false }
        do {
            guard try store.scanEnabled() else { return .idle }
            if interruptedWrites == nil {
                let recognition = try store.uncertainWriteAssetIDs().map(InterruptedWrite.recognition)
                let locations = try store.uncertainAutomaticLocationOperationIDs().map(InterruptedWrite.location)
                interruptedWrites = (recognition + locations)[...]
            }
        } catch { return .unavailable }

        guard let next = interruptedWrites?.popFirst() else { return .idle }
        do {
            switch next {
            case .recognition(let id):
                try await verifyUncertainWrite(assetID: id)
            case .location(let operationID):
                guard let operation = try store.peopleOperation(id: operationID),
                      operation.state == "needs_verification" else { return .skipped }
                let observed = try await read(operation.assetID)
                guard observed.id == operation.assetID else { return .skipped }
                try store.confirmPeopleWrite(operationID: operationID, description: observed.description, keywords: observed.keywords)
            }
            return .completed
        } catch { return .skipped }
    }

    private func verifyUncertainWrite(assetID: String) async throws {
        guard try store.result(assetID: assetID)?.writeState == .needsVerification else { throw StoreError.invalidTransition }
        let observed = try await read(assetID)
        guard observed.id == assetID else { throw StoreError.invalidTransition }
        try store.confirmWrite(assetID: assetID, description: observed.description, keywords: observed.keywords)
    }

    public func runOne() async -> WorkerStep {
        guard !running else { return .busy }
        running = true
        defer { running = false }
        let task: ClaimedTask
        do {
            guard let claimed = try store.claimNext(now: clock(), leaseSeconds: 180, kind: .write) else {
                return await prepareAutomaticWrite()
            }
            task = claimed
        } catch { return .unavailable }
        do {
            try Task.checkCancellation()
            guard let result = try store.result(assetID: task.assetID), result.writeState == .writing,
                  let snapshot = try store.snapshot(assetID: task.assetID) else { throw StoreError.invalidTransition }
            let before = PhotoMetadata(id: task.assetID, description: snapshot.description, keywords: snapshot.keywords)
            try Task.checkCancellation()
            let after = try await writeAndReadBack(task.assetID, before, result.description, result.keywords)
            guard after.id == task.assetID else { throw StoreError.invalidTransition }
            try store.confirmAndFinishWrite(task: task, now: clock(), description: after.description, keywords: after.keywords)
            return .completed
        } catch {
            do {
                try store.failTask(id: task.id, token: task.token, now: clock())
            } catch {
                try? store.markNeedsVerification(assetID: task.assetID)
                return .deferred
            }
            do {
                try Task.checkCancellation()
                try await verifyUncertainWrite(assetID: task.assetID)
                return .completed
            } catch { return .skipped }
        }
    }

    func runOneLocation() async -> WorkerStep {
        guard !running else { return .busy }
        running = true
        defer { running = false }
        let now = clock()
        locationRetryAfter = locationRetryAfter.filter { $0.value > now }
        let id: String
        do {
            guard let candidate = try store.nextAutomaticLocationWrite(skipping: Set(locationRetryAfter.keys)) else { return .idle }
            id = candidate
        } catch { return .unavailable }
        let before: PhotoMetadata
        let currentLocation: LocationCandidates?
        do {
            currentLocation = try await readLocation?(id)
            if let currentLocation, currentLocation.status != .localAddress {
                try store.recordLocationCandidates(assetID: id, value: currentLocation)
                return .skipped
            }
            before = try await read(id)
            guard before.id == id else { throw StoreError.invalidTransition }
            try Task.checkCancellation()
        } catch {
            return deferMetadataRead(id, queue: .location)
        }
        let operation: PeopleWriteOperation
        do {
            guard let prepared = try store.prepareAutomaticLocationWrite(assetID: id, description: before.description,
                                                                          keywords: before.keywords, currentLocation: currentLocation) else { return .completed }
            operation = prepared
        } catch StoreError.invalidTransition { return .skipped }
        catch { return .unavailable }
        do { try store.beginPeopleWrite(operationID: operation.id) }
        catch { return .unavailable }
        do {
            let after = try await writeAndReadBack(id, before, before.description, operation.addedKeywords)
            guard after.id == id else { throw StoreError.invalidTransition }
            try store.markPeopleWriteReturned(operationID: operation.id)
            try store.confirmPeopleWrite(operationID: operation.id, description: after.description, keywords: after.keywords)
            return .completed
        } catch {
            do { try store.markPeopleNeedsVerification(operationID: operation.id) }
            catch { return .unavailable }
            // A timeout can occur after Photos applied the write. Only perform a read here.
            if let observed = try? await read(id), observed.id == id,
               (try? store.confirmPeopleWrite(operationID: operation.id, description: observed.description, keywords: observed.keywords)) != nil {
                return .completed
            }
            return .skipped
        }
    }

    private func prepareAutomaticWrite() async -> WorkerStep {
        let now = clock()
        retryAfter = retryAfter.filter { $0.value > now }
        let id: String
        do {
            guard let candidate = try store.nextAutomaticWrite(skipping: Set(retryAfter.keys)) else { return .idle }
            id = candidate
        } catch { return .unavailable }
        let before: PhotoMetadata
        do {
            before = try await read(id)
            guard before.id == id else { throw StoreError.invalidTransition }
            try Task.checkCancellation()
        } catch {
            return deferMetadataRead(id, queue: .recognition)
        }
        let location = try? await readLocation?(id)
        do {
            try store.approveWrite(assetID: id, description: before.description, keywords: before.keywords,
                                   automatic: true, currentLocation: location, useCachedLocation: readLocation == nil)
            return .completed
        } catch StoreError.invalidTransition {
            // Pause, a privacy decision, or another write can win while Photos is being read.
            return .skipped
        } catch { return .unavailable }
    }

    private func deferMetadataRead(_ id: String, queue: Store.AutomaticWriteQueue) -> WorkerStep {
        guard !Task.isCancelled else { return .deferred }
        do { try store.moveAutomaticWriteToEnd(assetID: id, queue: queue) }
        catch { return .unavailable }

        let finishedAt = clock()
        let retryAt = finishedAt <= Int64.max - 60 ? finishedAt + 60 : Int64.max
        switch queue {
        case .recognition: retryAfter[id] = retryAt
        case .location: locationRetryAfter[id] = retryAt
        }
        return .skipped
    }
}
