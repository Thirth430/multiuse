import Foundation

/// Shared in-memory artwork cache. Remote artwork uses an ephemeral session so
/// authenticated image responses are not written to the shared disk URL cache.
actor ArtworkDataCache {
    static let shared = ArtworkDataCache()

    private let memoryCache = NSCache<NSString, NSData>()
    private let remoteSession: URLSession

    init() {
        memoryCache.countLimit = 180
        memoryCache.totalCostLimit = 48 * 1_024 * 1_024
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        remoteSession = URLSession(configuration: configuration)
    }

    func data(
        for url: URL,
        authorizationHeader: String? = nil,
        cachePartition: String? = nil
    ) async -> Data? {
        let key = "\(url.absoluteString)|\(cachePartition ?? "public")" as NSString
        if let cached = memoryCache.object(forKey: key) {
            return cached as Data
        }

        let data: Data?
        if url.isFileURL {
            data = await Task.detached(priority: .utility) {
                try? Data(contentsOf: url)
            }.value
        } else {
            do {
                var request = URLRequest(url: url)
                if let authorizationHeader {
                    request.setValue(authorizationHeader, forHTTPHeaderField: "Authorization")
                }
                let (responseData, response) = try await remoteSession.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse,
                      (200..<300).contains(httpResponse.statusCode) else { return nil }
                data = responseData
            } catch {
                return nil
            }
        }

        if let data {
            memoryCache.setObject(data as NSData, forKey: key, cost: data.count)
        }
        return data
    }
}
