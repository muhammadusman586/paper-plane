import AppKit
import PaperCrypto

@MainActor final class FriendSheet: NSView {
  let card = Sheet()
  let heading = NSTextField(labelWithString: "")
  let detail = NSTextField(wrappingLabelWithString: "")
  let code = NSTextField(labelWithString: "")
  let primary = FoldButton()
  let secondary = NSButton()
  var action: (() -> Void)?
  var alternate: (() -> Void)?

  init() {
    super.init(frame: NSRect(x: 0, y: 0, width: 388, height: 266))
    card.frame = bounds
    addSubview(card)
    heading.frame = NSRect(x: 48, y: 184, width: 292, height: 29)
    heading.font = .systemFont(ofSize: 21, weight: .semibold)
    detail.frame = NSRect(x: 48, y: 126, width: 292, height: 53)
    detail.font = .systemFont(ofSize: 14)
    detail.textColor = .secondaryLabelColor
    code.frame = NSRect(x: 48, y: 89, width: 298, height: 44)
    code.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
    code.maximumNumberOfLines = 2
    code.lineBreakMode = .byClipping
    primary.frame = NSRect(x: 213, y: 46, width: 127, height: 32)
    secondary.frame = NSRect(x: 44, y: 46, width: 130, height: 32)
    secondary.alignment = .left
    secondary.font = .systemFont(ofSize: 13, weight: .medium)
    for b in [primary, secondary] {
      b.target = self
      b.action = #selector(tap(_:))
      b.isBordered = false
    }
    for v in [heading, detail, code, primary, secondary] { card.addSubview(v) }
  }
  required init?(coder: NSCoder) { nil }
  @objc func tap(_ sender: NSButton) {
    if sender === primary { action?() } else { alternate?() }
  }
  func offerRetry(_ reason: KeyAccessError) {
    primary.keyEquivalent = ""
    heading.stringValue = "Can’t open your notes"
    detail.stringValue =
      switch reason {
      case .refused:
        "Paper Plane couldn’t open its keys. Choose Always Allow when your Mac asks again."
      case .cancelled: "You cancelled the request. Try again when you’re ready to allow access."
      case .locked: "Unlock your Mac. Paper Plane will try again automatically."
      case .unavailable: "Close any other copy of Paper Plane, then try again."
      }
    code.stringValue = ""
    primary.title = "Try again"
    secondary.title = "Not now"
    primary.isHidden = false
    secondary.isHidden = false
  }

  func offerReset() {
    primary.keyEquivalent = ""
    heading.stringValue = "Can’t open your notes"
    detail.stringValue =
      "Starting over clears saved notes and your connection on this Mac. You’ll need a new invite."
    code.stringValue = ""
    primary.title = "Start over"
    secondary.title = "Not now"
    primary.isHidden = false
    secondary.isHidden = false
  }

  func confirmRemoval(error: String?) {
    primary.keyEquivalent = ""
    heading.stringValue = "Remove this friend?"
    detail.stringValue =
      error
      ?? "Waiting notes will disappear. You’ll keep your draft. To reconnect, use a new invite."
    code.stringValue = ""
    primary.title = "Remove"
    secondary.title = "Cancel"
    primary.isHidden = false
    secondary.isHidden = false
  }

  func render(
    _ link: DeliveryState.Link, name: String, waiting: Bool, error: String? = nil,
    removalPending: Bool = false, askFriendToRemove: Bool = false, confirmingReset: Bool = false
  ) {
    primary.keyEquivalent = link == .blocked ? "\r" : ""
    primary.keyEquivalentModifierMask = []
    var title = name.isEmpty ? "Add a friend" : "\(name) · Add a friend"
    var text = "Make an invite or paste the one your friend sent you."
    var main = "Make invite"
    var other = "Paste invite"
    code.stringValue = ""
    switch link {
    case .empty:
      if askFriendToRemove {
        text =
          "This Mac couldn’t close your old connection. Ask your old friend to remove you, then add a friend."
      } else if removalPending {
        text =
          "You can add a friend now. We’ll keep trying to close the old connection for up to 7 days."
      }
    case .invited:
      title = "Invite ready"
      text = "Send it privately to one friend. It works once and expires in 10 minutes."
      main = "Copy invite"
      other = "Cancel"
    case .joining, .approved:
      title = "Waiting for your friend"
      text =
        link == .joining
        ? "You’ll compare fingerprints when they connect."
        : "You approved. They need to approve too."
      main = ""
      other = "Cancel"
    case .compare(let hash):
      title = "Compare fingerprints"
      text = "Call your friend. Approve only if every group matches on both Macs."
      let hex = hash.map { String(format: "%02X", $0) }
      code.stringValue = stride(from: 0, to: 32, by: 4).map { i in
        (i == 16 ? "\n" : i == 0 ? "" : " ") + hex[i..<i + 4].joined()
      }.joined()
      main = "Approve"
      other = "Don’t match"
    case .blocked:
      if confirmingReset {
        title = "Reset this connection?"
        text = "This will delete saved and waiting notes and end the friendship."
        main = "Cancel"
        other = "Reset"
      } else {
        title = "Connection paused"
        text = "We’ll keep trying. You can still read saved notes."
        main = "Close"
        other = "Reset…"
      }
    case .removing:
      title = "Connection closed"
      text = "Blocked on this Mac. We’ll keep trying to finish removal for up to 7 days."
      main = ""
      other = ""
    case .active: return
    }
    heading.stringValue = title
    detail.stringValue =
      error
      ?? (waiting && link != .removing && link != .blocked
        ? "Can’t connect right now. We’ll keep trying." : text)
    primary.title = main
    primary.isHidden = main.isEmpty
    secondary.title = other
    secondary.isHidden = other.isEmpty
  }
}
