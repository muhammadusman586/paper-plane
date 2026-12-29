import AppKit
import PaperCrypto

@MainActor final class Incoming: Desktop, NSWindowDelegate {
  let message: Data
  let mailbox: Mailbox
  var finished: (() -> Void)?
  var busy = false
  private(set) var operation: Task<Void, Never>?
  var destination = CGPoint.zero
  init(_ id: Data, mailbox: Mailbox, hidden: Bool) {
    message = id
    self.mailbox = mailbox
    super.init()
    self.hidden = hidden
    configure(menuEnabled: false)
    editor.delegate = self
  }

  func arrive(shown: Bool, left: Bool) {
    let frame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
    screenForLaunch = frame
    destination = CGPoint(x: frame.midX + (left ? -1 : 1) * frame.width * 0.24, y: frame.minY + 120)
    began = now
    state = shown ? .landed : .flying
    place(shown ? destination : CGPoint(x: frame.minX - 90, y: frame.midY))
    showPanel()
    trackPointer()
  }

  override func tick(_ time: Double) {
    guard state == .flying else {
      super.tick(time)
      return
    }
    let u = reduced ? 1 : min(1, (time - began) / 1.45)
    let t = 1 - pow(1 - u, 2)
    let start = screenForLaunch.minX - 90
    plane.lift = 1 - u
    place(
      CGPoint(
        x: start + (destination.x - start) * t,
        y: destination.y + (screenForLaunch.midY - destination.y) * (1 - ease(u)) + 35
          * sin(.pi * u)), angle: -0.24 * sin(.pi * u))
    if u == 1 {
      clock?.invalidate()
      operation = Task {
        do {
          try await mailbox.landed(message)
          if finished != nil { state = .landed }
        } catch { retire() }
      }
    }
  }

  override func advance() {
    guard !busy else { return }
    if state == .reading {
      editor.close()
      return
    }
    guard state == .landed else { return }
    busy = true
    operation = Task {
      defer { busy = false }
      do {
        let text = try await mailbox.read(message)
        guard finished != nil else { return }
        note.string = text
        note.fit()
        super.advance()
      } catch { retire() }
    }
  }

  func windowWillClose(_ notification: Notification) {
    guard state == .reading, !busy else { return }
    busy = true
    operation = Task {
      try? await mailbox.dismiss(message)
      retire()
    }
  }
  func retire() {
    state = .writing
    panel.orderOut(nil)
    editor.orderOut(nil)
    note.string = ""
    plane.snapshot = nil
    finished?()
    finished = nil
  }
}
