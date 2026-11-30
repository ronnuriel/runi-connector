import Foundation

// The bundle records the complete tag so a later beta or a stable release with
// the same CFBundleShortVersionString can still be offered as an upgrade.
struct WidgetVersion: Comparable {
  let components: [Int]
  let beta: Int?

  init?(tag: String) {
    guard
      let match = tag.wholeMatch(of: #/widget-v([0-9]+\.[0-9]+(?:\.[0-9]+)?)(?:-beta\.([0-9]+))?/#)
    else { return nil }
    let parts = match.1.split(separator: ".").map { Int($0) }
    guard parts.allSatisfy({ $0 != nil }) else { return nil }
    var values = parts.compactMap { $0 }
    if values.count == 2 { values.append(0) }
    components = values
    if let suffix = match.2 {
      guard let number = Int(suffix) else { return nil }
      beta = number
    } else {
      beta = nil
    }
  }

  static func < (lhs: Self, rhs: Self) -> Bool {
    if lhs.components != rhs.components {
      return lhs.components.lexicographicallyPrecedes(rhs.components)
    }
    guard let left = lhs.beta else { return false }
    return rhs.beta.map { left < $0 } ?? true
  }
}

struct WidgetRelease: Decodable {
  struct Asset: Decodable {
    let name: String
    let state: String
  }

  let tag_name: String
  let draft: Bool
  let prerelease: Bool
  let assets: [Asset]
}

struct AppUpdate {
  let version: WidgetVersion
  let label: String
  let installer: URL
  let isUnsigned: Bool

  static let repository = "ronnuriel/runi-connector"

  static var architecture: String {
    #if arch(arm64)
      return "arm64"
    #else
      var translated: Int32 = 0
      var size = MemoryLayout.size(ofValue: translated)
      let found = sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0)
      return found == 0 && translated == 1 ? "arm64" : "x86_64"
    #endif
  }

  static func newest(
    in releases: [WidgetRelease], after current: WidgetVersion, architecture: String
  ) -> Self? {
    releases.compactMap { release -> Self? in
      guard !release.draft, let version = WidgetVersion(tag: release.tag_name), version > current,
        current.beta != nil || (!release.prerelease && version.beta == nil)
      else { return nil }
      let label = String(release.tag_name.dropFirst("widget-v".count))
      let number = label.prefix { $0 != "-" }
      let base = "Reichman-Courses-" + number + "-" + architecture
      let files = release.assets.filter { $0.state == "uploaded" }.map(\.name)
      guard let name = [base + ".pkg", base + "-unsigned.pkg"].first(where: files.contains),
        let url = URL(
          string: "https://github.com/\(repository)/releases/download/\(release.tag_name)/\(name)")
      else { return nil }
      return Self(
        version: version, label: label, installer: url, isUnsigned: name.hasSuffix("-unsigned.pkg"))
    }.max { $0.version < $1.version }
  }

  static func check(installedTag: String, architecture: String) async throws -> Self? {
    guard let current = WidgetVersion(tag: installedTag) else {
      throw URLError(.cannotParseResponse)
    }
    var page = 1
    var best: Self?
    while true {
      try Task.checkCancellation()
      let url = URL(
        string: "https://api.github.com/repos/\(repository)/releases?per_page=100&page=\(page)")!
      var request = URLRequest(
        url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
      request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
      request.setValue("Reichman-Courses-macOS", forHTTPHeaderField: "User-Agent")
      let (data, response) = try await URLSession.shared.data(for: request)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        throw URLError(.badServerResponse)
      }
      let releases = try JSONDecoder().decode([WidgetRelease].self, from: data)
      if let newer = newest(in: releases, after: current, architecture: architecture),
        newer.version > (best?.version ?? current)
      {
        best = newer
      }
      if releases.count < 100 { return best }
      page += 1
    }
  }
}
