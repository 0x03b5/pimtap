import Foundation

final class PluginHTTP: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func fetch(_ request: URLRequest, limit: Int = 1024 * 1024) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config, delegate: PluginHTTP(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await read(request, using: session, limit: limit)
        } onCancel: {
            session.invalidateAndCancel()
        }
    }

    private static func read(_ request: URLRequest, using session: URLSession, limit: Int) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        var result = Data()
        for try await byte in bytes {
            guard result.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            result.append(byte)
        }
        return result
    }
}
