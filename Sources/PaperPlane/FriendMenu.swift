import AppKit

enum QuietChoice: Int, CaseIterable {
  case hour, morning, indefinite, off

  var title: String {
    switch self {
    case .hour: "For 1 Hour"
    case .morning: "Until Tomorrow at 8 AM"
    case .indefinite: "Until Turned Off"
    case .off: "Turn Off Quiet Time"
    }
  }

  func deadline(now: Date = .now, calendar: Calendar = .current) -> UInt64? {
    switch self {
    case .hour: return UInt64(now.timeIntervalSince1970) + 3600
    case .morning:
      guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
        let morning = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow)
      else { return nil }
      return UInt64(morning.timeIntervalSince1970)
    case .indefinite: return .max
    case .off: return nil
    }
  }
}

extension Desktop: NSMenuItemValidation {
  func addFriendControls(to items: NSMenu) {
    let choices = NSMenu()
    for choice in QuietChoice.allCases {
      let item = choices.addItem(
        withTitle: choice.title, action: #selector(setQuiet(_:)), keyEquivalent: "")
      item.target = self
      item.tag = choice.rawValue
    }
    choices.addItem(.separator())
    choices.addItem(withTitle: "Notes expire 7 days after sending.", action: nil, keyEquivalent: "")
      .isEnabled = false
    items.addItem(withTitle: "Quiet Time", action: nil, keyEquivalent: "").submenu = choices
    items.addItem(withTitle: "Remove Friend…", action: #selector(removeFriend), keyEquivalent: "")
      .target = self
  }

  func updateQuietMenu(_ deadline: UInt64?) {
    for menu in [NSApp.mainMenu?.items.first?.submenu, status?.menu] {
      guard
        let item = menu?.items.first(where: {
          $0.submenu?.items.first?.action == #selector(setQuiet(_:))
        })
      else { continue }
      if let deadline {
        let end =
          deadline == .max
          ? "On"
          : "Until "
            + Date(timeIntervalSince1970: Double(deadline)).formatted(
              date: .omitted, time: .shortened)
        item.title = "Quiet Time · " + end
      } else {
        item.title = "Quiet Time"
      }
    }
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(removeFriend):
      return friends?.connected == true && friends?.editing == false && !sending
        && friends?.confirming == false
    case #selector(setQuiet(_:)):
      return friends?.ready == true && friends?.editing == false
        && (item.tag != QuietChoice.off.rawValue || friends?.quietUntil != nil)
    default: return true
    }
  }

  @objc func setQuiet(_ sender: NSMenuItem) {
    guard let choice = QuietChoice(rawValue: sender.tag) else { return }
    friends?.change(.quiet(choice.deadline()))
  }

  @objc func removeFriend() { friends?.askToRemove() }
}
