import Foundation

enum RelayFailure: Error { case offline, full, rejected }

final class Relay: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let address: URL
  var environment: UInt8 { address.scheme == "https" ? 1 : 0 }
  private let done = DispatchSemaphore(value: 0)
  private var bytes = Data()
  private var ok = false
  init(_ address: String) throws {
    guard let url = URL(string: address, encodingInvalidCharacters: false) else {
      throw PaperError.malformed
    }
    if url.scheme == "https" {
      guard let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
        url.query == nil, url.fragment == nil, !address.contains("%"),
        (1...65535).contains(url.port ?? 443)
      else { throw PaperError.malformed }
      let origin = "https://" + host + (url.port.map { ":\($0)" } ?? "")
      guard address == origin || address == origin + "/" else { throw PaperError.malformed }
    } else {
      guard let port = url.port, (1...65535).contains(port),
        address == "http://127.0.0.1:\(port)" || address == "http://127.0.0.1:\(port)/"
      else { throw PaperError.malformed }
    }
    self.address = url
  }

  func post(_ frame: Frame) throws -> Frame {
    let config = URLSessionConfiguration.ephemeral
    config.connectionProxyDictionary = [:]
    config.urlCache = nil
    let cancelling =
      (frame.kind == .challengeRequest || frame.kind == .request)
      && frame.bytes[22] == RelayOperation.cancel.rawValue
    config.timeoutIntervalForResource = cancelling ? 0.3 : 3
    let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    bytes = Data()
    ok = false
    var request = URLRequest(url: address)
    request.httpMethod = "POST"
    request.httpBody = frame.bytes
    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    session.dataTask(with: request).resume()
    done.wait()
    guard ok else { throw RelayFailure.offline }
    return try Frame(bytes, environment: frame.environment)
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) { completionHandler(nil) }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    if bytes.count + data.count > 4096 {
      dataTask.cancel()
      return
    }
    bytes.append(data)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    ok = error == nil && (task.response as? HTTPURLResponse)?.statusCode == 200
    done.signal()
  }
}
