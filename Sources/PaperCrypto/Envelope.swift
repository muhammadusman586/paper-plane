import CryptoKit
import Foundation

typealias Agreement = Curve25519.KeyAgreement
typealias Signing = Curve25519.Signing

func randomBytes(_ size: SymmetricKeySize = .bits256) -> Data {
  SymmetricKey(size: size).withUnsafeBytes { Data($0) }
}

struct Identity: Codable {
  let agreement: Data
  let signing: Data

  init() {
    agreement = Agreement.PrivateKey().rawRepresentation
    signing = Signing.PrivateKey().rawRepresentation
  }

  var privateKey: Agreement.PrivateKey {
    get throws { try Agreement.PrivateKey(rawRepresentation: agreement) }
  }
  var signer: Signing.PrivateKey {
    get throws { try Signing.PrivateKey(rawRepresentation: signing) }
  }
  var keys: Data {
    get throws { try privateKey.publicKey.rawRepresentation + signer.publicKey.rawRepresentation }
  }

  func signed(_ bytes: Data) throws -> Frame {
    guard bytes.count >= 5 else { throw PaperError.malformed }
    return try Frame(bytes + signer.signature(for: bytes), environment: bytes[3])
  }

  func seal(_ body: Data, header: Data, peer: Data, secret: Data? = nil) throws -> Frame {
    guard header.count >= 5 else { throw PaperError.malformed }
    let recipient = try Agreement.PublicKey(rawRepresentation: peer.prefix(32))
    var sender: HPKE.Sender
    if let secret {
      sender = try HPKE.Sender(
        recipientKey: recipient, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: header.prefix(5),
        authenticatedBy: privateKey, presharedKey: SymmetricKey(data: secret),
        presharedKeyIdentifier: header.part(5, 21))
    } else {
      guard header.prefix(5) == Kind.note.prefix(header[3]) else { throw PaperError.invalidState }
      sender = try HPKE.Sender(
        recipientKey: recipient, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: header.prefix(5),
        authenticatedBy: privateKey)
    }
    let ciphertext = try sender.seal(body, authenticating: header)
    return try Frame(header + sender.encapsulatedKey + ciphertext, environment: header[3])
  }

  func open(_ frame: Frame, peer: Data, secret: Data? = nil) throws -> Data {
    let d = frame.bytes
    let sender = try Agreement.PublicKey(rawRepresentation: peer.prefix(32))
    var recipient: HPKE.Recipient
    let n: Int
    if let secret {
      guard frame.kind == .claim || frame.kind == .confirmation else {
        throw PaperError.invalidState
      }
      n = 182
      recipient = try HPKE.Recipient(
        privateKey: privateKey, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: d.prefix(5),
        encapsulatedKey: d.part(n, n + 32), authenticatedBy: sender,
        presharedKey: SymmetricKey(data: secret), presharedKeyIdentifier: d.part(5, 21))
    } else {
      guard frame.kind == .note else { throw PaperError.invalidState }
      n = 118
      recipient = try HPKE.Recipient(
        privateKey: privateKey, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: d.prefix(5),
        encapsulatedKey: d.part(n, n + 32), authenticatedBy: sender)
    }
    return try recipient.open(d.dropFirst(n + 32), authenticating: d.prefix(n))
  }
}
