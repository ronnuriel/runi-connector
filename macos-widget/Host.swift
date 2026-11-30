import AppKit
import SwiftUI
import WidgetKit

final class HostDelegate: NSObject, NSApplicationDelegate {
  private var window: NSWindow?
  private let model = DashboardModel()

  func applicationDidFinishLaunching(_ notification: Notification) {
    let menu = NSMenu()
    let appMenu = NSMenu()
    appMenu.addItem(
      withTitle: "סגירת Reichman Courses", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    let appItem = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
    appItem.submenu = appMenu
    let windowMenu = NSMenu(title: "חלון")
    windowMenu.addItem(
      withTitle: "סגירת חלון", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let windowItem = menu.addItem(withTitle: "חלון", action: nil, keyEquivalent: "")
    windowItem.submenu = windowMenu
    NSApp.mainMenu = menu
    NSApp.windowsMenu = windowMenu

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 650, height: 535),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window.title = "Reichman Courses"
    window.minSize = NSSize(width: 510, height: 370)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Dashboard(model: model))
    window.center()
    window.setFrameAutosaveName("ReichmanDashboard")
    self.window = window
    showWindow()
    if CourseHost.isPackaged {
      do { try CourseHost.enableBackgroundRefresh() } catch {
        model.agentWarning = "הרענון האוטומטי לא הופעל. אפשר לרענן מהחלון."
      }
    }
    model.refresh()
  }

  private func showWindow() {
    window?.deminiaturize(nil)
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showWindow()
    return true
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls where url.scheme == "https" && url.host == "moodle.runi.ac.il" {
      NSWorkspace.shared.open(url)
    }
  }
}

@main
struct CourseHost {
  static let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/widget-feed")
  static var isPackaged: Bool { FileManager.default.isExecutableFile(atPath: helper.path) }

  static func worker(_ args: [String] = []) -> Process {
    let proc = Process()
    if isPackaged {
      proc.executableURL = helper
      proc.arguments = args
    } else {
      proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
      proc.arguments =
        [Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/refresh.py").path] + args
    }
    proc.standardError = FileHandle.nullDevice
    return proc
  }

  // Keeping stdin open keeps the connector serving the local sign-in page for both accounts.
  static func startSignIn() throws -> (URL, FileHandle) {
    let proc = worker(["--connect"])
    let output = Pipe()
    let input = Pipe()
    proc.standardOutput = output
    proc.standardInput = input
    try proc.run()
    var line = Data()
    while line.count < 256 {
      let byte = output.fileHandleForReading.readData(ofLength: 1)
      if byte.isEmpty || byte.first == 10 { break }
      line.append(byte)
    }
    guard let url = URL(string: String(decoding: line, as: UTF8.self)),
      url.scheme == "http", url.host == "127.0.0.1", url.port != nil
    else {
      input.fileHandleForWriting.closeFile()
      throw URLError(.cannotConnectToHost)
    }
    return (url, input.fileHandleForWriting)
  }

  static func enableBackgroundRefresh() throws {
    let label = "local.reichman.widget-refresh"
    let agentFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/LaunchAgents")
    let plist = agentFolder.appendingPathComponent(label + ".plist")
    guard let exec = Bundle.main.executableURL else { throw CocoaError(.fileNoSuchFile) }
    let job: [String: Any] = [
      "Label": label, "ProgramArguments": [exec.path, "--if-added"],
      "StartInterval": 1800, "LimitLoadToSessionType": "Aqua",
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
    let domain = "gui/" + String(getuid())
    func launchctl(_ args: [String]) throws -> Bool {
      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
      proc.arguments = args
      proc.standardOutput = FileHandle.nullDevice
      proc.standardError = FileHandle.nullDevice
      try proc.run()
      proc.waitUntilExit()
      return proc.terminationStatus == 0
    }
    try FileManager.default.createDirectory(at: agentFolder, withIntermediateDirectories: true)
    let changed = (try? Data(contentsOf: plist)) != data
    if changed { try data.write(to: plist, options: .atomic) }
    let id = domain + "/" + label
    if try launchctl(["print", id]) {
      if !changed { return }
      guard try launchctl(["bootout", id]) else { throw CocoaError(.executableLoad) }
    }
    guard try launchctl(["bootstrap", domain, plist.path]) else {
      throw CocoaError(.executableLoad)
    }
  }

  static func refresh() -> Bool {
    let proc = worker()
    let pipe = Pipe()
    proc.standardOutput = pipe
    do {
      try proc.run()
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      proc.waitUntilExit()
      guard proc.terminationStatus == 0 else { return false }
      let snap = try JSONDecoder().decode(Summary.self, from: data)
      let folder = Summary.file.deletingLastPathComponent()
      try FileManager.default.createDirectory(
        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try JSONEncoder().encode(snap).write(to: Summary.file, options: .atomic)
      WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
      return true
    } catch { return false }
  }
  static func main() {
    if CommandLine.arguments.contains("--refresh") { exit(refresh() ? 0 : 1) }
    if !CommandLine.arguments.contains("--if-added") {
      let application = NSApplication.shared
      let delegate = HostDelegate()
      application.delegate = delegate
      application.setActivationPolicy(.regular)
      withExtendedLifetime(delegate) { application.run() }
      return
    }
    WidgetCenter.shared.getCurrentConfigurations { result in
      switch result {
      case .success(let widgets):
        if widgets.contains(where: { $0.kind == widgetKind }) {
          DispatchQueue.global().async { exit(refresh() ? 0 : 1) }
        } else {
          exit(0)
        }
      case .failure: exit(1)
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 200) { exit(1) }
    dispatchMain()
  }
}
