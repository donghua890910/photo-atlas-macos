import Foundation
import Photos
import AppKit

public enum LocalPreview {
    /// Fetches a preview from iCloud when the image is not available locally.
    public static func jpeg(id: String, size: Int) async -> Data? {
        try? await requiredJPEG(id: id, size: size)
    }

    public static func requiredJPEG(id: String, size: Int) async throws -> Data {
        guard (1...2048).contains(size) else { throw StoreError.invalidInput }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw PreviewFailure.assetUnavailable
        }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw PreviewFailure.assetNotFound
        }
        let request = PreviewRequest()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                request.start(asset: asset, size: size, continuation: continuation)
            }
        } onCancel: {
            request.finish(.failure(CancellationError()), cancel: true)
        }
    }
}

// PhotoKit can call back before returning its request ID. The lock serializes
// completion, the deadline, and cancellation without holding it across PhotoKit calls.
private final class PreviewRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Data, Error>?
    private var continuation: CheckedContinuation<Data, Error>?
    private var requestID: PHImageRequestID?
    private var shouldCancel = false

    func start(asset: PHAsset, size: Int, continuation: CheckedContinuation<Data, Error>) {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(with: result)
            return
        }
        self.continuation = continuation
        lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .seconds(20)) { [weak self] in
            self?.finish(.failure(URLError(.timedOut)), cancel: true)
        }

        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        let manager = PHImageManager.default()
        let id = manager.requestImage(for: asset, targetSize: CGSize(width: size, height: size),
                                      contentMode: .aspectFit, options: options) { [weak self] image, info in
            guard let self else { return }
            if info?[PHImageErrorKey] != nil || info?[PHImageCancelledKey] as? Bool == true {
                self.finish(.failure(PreviewFailure.assetUnavailable))
                return
            }
            guard info?[PHImageResultIsDegradedKey] as? Bool != true else { return }
            let jpeg = autoreleasepool {
                image?.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap {
                    NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
                }
            }
            if let jpeg { self.finish(.success(jpeg)) }
            else if info?[PHImageResultIsInCloudKey] as? Bool == true { self.finish(.failure(PreviewFailure.assetUnavailable)) }
            else { self.finish(.failure(PreviewFailure.noLocalPreview)) }
        }
        lock.lock()
        requestID = id
        let cancel = shouldCancel
        lock.unlock()
        if cancel { manager.cancelImageRequest(id) }
    }

    func finish(_ result: Result<Data, Error>, cancel: Bool = false) {
        lock.lock()
        guard self.result == nil else { lock.unlock(); return }
        self.result = result
        shouldCancel = cancel
        let id = requestID
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
        if cancel, let id { PHImageManager.default().cancelImageRequest(id) }
    }
}
