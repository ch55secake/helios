import Foundation

extension URLSession {
  static func localService() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForResource = 3
    config.connectionProxyDictionary = [:]
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
  }

  func read(_ request: URLRequest, limit: Int, status: Int = 200) async throws -> Data {
    let (bytes, response) = try await bytes(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == status else {
      throw URLError(.badServerResponse)
    }
    var data = Data()
    for try await byte in bytes {
      guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
      data.append(byte)
    }
    return data
  }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
  ) async -> URLRequest? { nil }
}
