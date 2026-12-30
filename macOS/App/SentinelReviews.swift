import SwiftUI

struct ReviewTopic: Identifiable {
  let id, section, title, guidance, button, target: String
  let days: Int
  init(
    _ id: String, _ section: String, _ title: String, _ guidance: String, _ button: String,
    _ target: String, _ days: Int = 7
  ) {
    self.id = id
    self.section = section
    self.title = title
    self.guidance = guidance
    self.button = button
    self.target = target
    self.days = days
  }
  var online: Bool { target.hasPrefix("https://") }
  static let all = [
    ReviewTopic(
      "passwords", "Identity", "Compromised and reused passwords",
      "In Passwords → Security, check compromised, weak and reused entries. Enable Detect Compromised Passwords in Settings. Repeat for any other vault. Never copy passwords into Jobdeck.",
      "Open Passwords", "passwords"),
    ReviewTopic(
      "breaches", "Identity", "Email breach alerts",
      "Have I Been Pwned offers verified email alerts. Enrol each address you choose on its website and review new notices. A match describes a known breach. Check the affected account and replace reused passwords.",
      "Have I Been Pwned", "https://haveibeenpwned.com/NotifyMe"),
    ReviewTopic(
      "exposure", "Identity", "Personal information in search",
      "Review Google Results about you. Opt in there if available to monitor contact details. A removed search result can still exist on the original website.",
      "Google search privacy", "https://myactivity.google.com/results-about-you"),
    ReviewTopic(
      "apple", "Accounts", "Apple Account and devices",
      "Check trusted devices, recovery methods and two-factor authentication. Review unfamiliar devices and apps using Sign in with Apple.",
      "Apple Account", "https://account.apple.com/"),
    ReviewTopic(
      "google", "Accounts", "Google sessions and app access",
      "Review recent activity, signed-in devices, two-step verification, recovery options and third-party connections.",
      "Google security", "https://myaccount.google.com/security"),
    ReviewTopic(
      "microsoft", "Accounts", "Microsoft sign-ins",
      "Review recent sign-ins, MFA, recovery details and app permissions for the account behind OneDrive.",
      "Microsoft security", "https://account.microsoft.com/security"),
    ReviewTopic(
      "linked", "Accounts", "WhatsApp linked devices",
      "On each phone, open WhatsApp → Settings → Linked Devices. Compare active sessions and last use with the devices you recognize. The local bridge cannot see the entire list.",
      "Check local bridges", "whatsapp"),
    ReviewTopic(
      "access", "Apps", "Powerful app permissions",
      "In Privacy & Security check Full Disk Access, Accessibility, Automation, Input Monitoring and Screen & System Audio Recording. Confirm each app still needs access.",
      "Privacy & Security", "privacy", 30),
    ReviewTopic(
      "sensors", "Apps", "Camera, microphone and location",
      "Review Camera, Microphone, Contacts, Photos and Location Services. Check browser site permissions separately.",
      "Privacy & Security", "privacy", 30),
    ReviewTopic(
      "startupReview", "Apps", "Login items and extensions",
      "Review apps allowed to run in the background and browser extensions. Jobdeck observes launch files separately.",
      "Login items", "login", 30),
    ReviewTopic(
      "sharingReview", "Apps", "Remote access permissions",
      "Check Remote Management, Screen Sharing, Remote Login and File Sharing. Review allowed users for services you keep on.",
      "Sharing settings", "sharing"),
    ReviewTopic(
      "onedrive", "Data", "OneDrive sharing",
      "Under Shared and Manage access, check the Developer folder, parent permissions and public links. Review private session files and backups before changing mirror exclusions.",
      "OneDrive", "https://onedrive.live.com/"),
    ReviewTopic(
      "drive", "Data", "Google Drive sharing",
      "Inspect shared folders, collaborators and anyone-with-link access to sensitive files.",
      "Google Drive", "https://drive.google.com/drive/my-drive", 30),
    ReviewTopic(
      "icloud", "Data", "iCloud sharing",
      "Review iCloud Drive shared folders, Photos shared albums, Family Sharing and app access to iCloud data.",
      "iCloud", "https://www.icloud.com/iclouddrive/", 30),
    ReviewTopic(
      "restore", "Data", "Backup recovery",
      "Confirm a recent successful backup, check encryption and test restoring an unimportant file to a separate location. A synchronized mirror alone can replicate deletions.",
      "Time Machine", "backup", 30),
  ]
}

@MainActor
func openSentinelTarget(_ key: String, model: Dashboard) {
  if key == "whatsapp" {
    model.communications.open(.overview)
    model.area = .whatsapp
    return
  }
  let panes = [
    "privacy": "com.apple.preference.security", "firewall": "com.apple.Network-Settings.extension",
    "sharing": "com.apple.Sharing-Settings.extension",
    "updates": "com.apple.Software-Update-Settings.extension",
    "login": "com.apple.LoginItems-Settings.extension",
    "users": "com.apple.Users-Groups-Settings.extension",
    "backup": "com.apple.TimeMachine-Settings.extension", "settings": "com.apple.systempreferences",
  ]
  let ws = NSWorkspace.shared
  if key == "applications" {
    ws.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
    return
  }
  if let pane = panes[key], let url = URL(string: "x-apple.systempreferences:" + pane), ws.open(url)
  {
    return
  }
  if key == "developer" {
    ws.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer"))
    return
  }
  if key == "activity" || key == "passwords" {
    let app = key == "activity" ? "Utilities/Activity Monitor.app" : "Passwords.app"
    if ws.open(URL(fileURLWithPath: "/System/Applications/" + app)) { return }
  }
  if key == "sip" {
    ws.open(URL(string: "https://support.apple.com/en-us/102149")!)
    return
  }
  if ReviewTopic.all.contains(where: { $0.online && $0.target == key }), let url = URL(string: key)
  {
    ws.open(url)
    return
  }
  ws.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
}
