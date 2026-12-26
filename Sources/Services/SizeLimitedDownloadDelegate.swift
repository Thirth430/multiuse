import Foundation

/// Cancels URLSession downloads before a server response can exceed the caller's limit.
/// URLSession invokes the delegate away from the provider's main actor, so access to
/// the outcome flag is protected explicitly and this instance is safe to send.
final class SizeLimitedDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let maximumBytes: Int64
    private let lock = NSLock()
    private var exceededLimit = false

    init(maximumBytes: Int64) {
        self.maximumBytes = max(0, maximumBytes)
    }

    var didExceedLimit: Bool {
        lock.lock()
        defer { lock.unlock() }
        return exceededLimit
    }

    /// Returns true when either the advertised response length or downloaded bytes
    /// exceed the cap. Keeping this decision separate makes it straightforward to test.
    func shouldCancel(totalBytesWritten: Int64, totalBytesExpected: Int64) -> Bool {
        guard totalBytesWritten > maximumBytes || totalBytesExpected > maximumBytes else { return false }
        lock.lock()
        exceededLimit = true
        lock.unlock()
        return true
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if shouldCancel(totalBytesWritten: totalBytesWritten, totalBytesExpected: totalBytesExpectedToWrite) {
            downloadTask.cancel()
        }
    }
}
