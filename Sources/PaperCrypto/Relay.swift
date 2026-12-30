import Foundation

enum RelayFailure: Error { case offline, full, rejected }

final class Relay: Sendable {
  private let address: URL
  var environment: UInt8 { address.scheme == "https" ? 1 : 0 }
  private let session: URLSession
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
    let config = URLSessionConfiguration.ephemeral
    config.connectionProxyDictionary = [:]
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = url.scheme == "https" ? 15 : 3
    session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
  }

  deinit { session.finishTasksAndInvalidate() }

  func post(_ frame: Frame) async throws -> Frame {
    var request = URLRequest(url: address)
    request.httpMethod = "POST"
    request.httpBody = frame.bytes
    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    var bytes = Data()
    do {
      let (stream, response) = try await session.bytes(for: request)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        stream.task.cancel()
        throw RelayFailure.offline
      }
      for try await byte in stream {
        guard bytes.count < 4096 else {
          stream.task.cancel()
          throw RelayFailure.offline
        }
        bytes.append(byte)
      }
    } catch { throw RelayFailure.offline }
    return try Frame(bytes, environment: frame.environment)
  }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
