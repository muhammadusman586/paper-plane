import CryptoKit
import Foundation
import Testing

@testable import PaperCrypto

@Test func rfc9180AppendixA23AndA24() throws {
  let file = try #require(Bundle.module.url(forResource: "RFC9180", withExtension: "json"))
  let vectors = try JSONDecoder().decode([[String: String]].self, from: Data(contentsOf: file))
  #expect(vectors.count == 2)
  for (index, vector) in vectors.enumerated() {
    func value(_ key: String) throws -> Data {
      let hex = Array(try #require(vector[key]).utf8)
      return try Data(
        stride(from: 0, to: hex.count, by: 2).map { i in
          try #require(UInt8(String(decoding: hex[i...i + 1], as: UTF8.self), radix: 16))
        })
    }
    let key = try Agreement.PrivateKey(rawRepresentation: value("skRm"))
    let sender = try Agreement.PublicKey(rawRepresentation: value("pkSm"))
    var recipient: HPKE.Recipient
    if index == 0 {
      recipient = try HPKE.Recipient(
        privateKey: key, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: value("info"),
        encapsulatedKey: value("enc"), authenticatedBy: sender)
    } else {
      recipient = try HPKE.Recipient(
        privateKey: key, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: value("info"),
        encapsulatedKey: value("enc"), authenticatedBy: sender,
        presharedKey: SymmetricKey(data: value("psk")), presharedKeyIdentifier: value("psk_id"))
    }
    let plaintext = try recipient.open(value("ct"), authenticating: value("aad"))
    #expect(try plaintext == value("pt"))
  }
}
