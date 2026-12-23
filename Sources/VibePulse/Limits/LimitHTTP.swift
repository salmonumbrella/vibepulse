import Foundation

/// Reads one JSON document with an API key. Blocks, so call it off the main thread.
enum LimitHTTP {
  static func get(_ url: URL, key: String, timeout: TimeInterval = 20) throws -> Data {
    let session = URLSession(
      configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let done = DispatchSemaphore(value: 0)
    var outcome: (data: Data?, response: URLResponse?, error: Error?)
    session.dataTask(with: request(url, key: key, timeout: timeout)) {
      outcome = ($0, $1, $2)
      done.signal()
    }.resume()
    done.wait()
    if let error = outcome.error {
      throw (error as? URLError)?.code == .timedOut ? LimitFailure.timedOut : .failed
    }
    return try check(
      outcome.data ?? Data(), status: (outcome.response as? HTTPURLResponse)?.statusCode ?? 0)
  }

  static func request(_ url: URL, key: String, timeout: TimeInterval) -> URLRequest {
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    return request
  }

  static func check(_ data: Data, status: Int) throws -> Data {
    switch status {
    case 200: return data
    case 401, 403: throw LimitFailure.keyRejected
    default: throw LimitFailure.failed
    }
  }

  /// A redirect could carry the key to another host, so none is followed.
  final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }
}
