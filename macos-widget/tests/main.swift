import Foundation

func local(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ minute: Int = 0) -> Date {
  deadlineCalendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: minute))!
}
func check(_ from: Date, _ until: Date, _ expected: String) {
  precondition(remainingDays(until: until.timeIntervalSince1970, at: from) == expected)
}
check(local(2026, 11, 26, 12), local(2026, 12, 3, 23, 59), "בעוד 7 ימים")
check(local(2026, 11, 26, 12), local(2026, 12, 7, 18, 30), "בעוד 11 ימים")
check(local(2026, 12, 2, 23, 59), local(2026, 12, 3, 0, 1), "מחר")
check(local(2026, 12, 3, 0), local(2026, 12, 3, 23, 59), "היום")
check(local(2026, 3, 26, 23, 59), local(2026, 3, 28, 0), "בעוד יומיים")
check(local(2026, 10, 24, 0), local(2026, 10, 26, 23, 59), "בעוד יומיים")
print("6 calendar checks passed")

func release(_ tag: String, _ names: [String], draft: Bool = false) -> WidgetRelease {
  WidgetRelease(
    tag_name: tag, draft: draft, prerelease: tag.contains("-beta."),
    assets: names.map { WidgetRelease.Asset(name: $0, state: "uploaded") })
}
let currentBeta = WidgetVersion(tag: "widget-v2.7-beta.1")!
let same = release("widget-v2.7-beta.1", ["Reichman-Courses-2.7-arm64-unsigned.pkg"])
let later = release("widget-v2.7-beta.10", same.assets.map(\.name))
let stable = release(
  "widget-v2.7", ["Reichman-Courses-2.7-arm64.pkg", "Reichman-Courses-2.7-arm64-unsigned.pkg"])
let intel = release("widget-v2.10-beta.1", ["Reichman-Courses-2.10-x86_64-unsigned.pkg"])
let draft = release("widget-v3.0", ["Reichman-Courses-3.0-arm64.pkg"], draft: true)
let unrelated = release("v12.0", ["Reichman-Courses-12.0-arm64.pkg"])
let missing = release("widget-v4.0", ["Source.zip"])
let next = AppUpdate.newest(
  in: [intel, stable, same, later, draft, unrelated, missing], after: currentBeta,
  architecture: "arm64")!
precondition(next.label == "2.7" && !next.isUnsigned)
precondition(
  next.installer.absoluteString
    == "https://github.com/ronnuriel/runi-connector/releases/download/widget-v2.7/Reichman-Courses-2.7-arm64.pkg"
)
precondition(
  AppUpdate.newest(in: [later], after: currentBeta, architecture: "arm64")?.label == "2.7-beta.10")
precondition(
  AppUpdate.newest(in: [same, draft, missing, intel], after: currentBeta, architecture: "arm64")
    == nil)
precondition(
  AppUpdate.newest(in: [intel], after: WidgetVersion(tag: "widget-v2.7")!, architecture: "x86_64")
    == nil)
precondition(
  AppUpdate.newest(in: [intel], after: currentBeta, architecture: "x86_64")?.isUnsigned == true)
precondition(WidgetVersion(tag: "widget-v2.10")! > WidgetVersion(tag: "widget-v2.9.9")!)
print("Widget update selection checks passed")

let priorCache = Data("""
  {"updated":1,"connected":true,"tasks":[{"title":"A","course":"C","url":"","draft":false}],
   "posts":[{"course":"C","task":"A","text":"U","question":false,"important":true}]}
  """.utf8)
let priorSummary = try JSONDecoder().decode(Summary.self, from: priorCache)
precondition(priorSummary.courses == nil && priorSummary.tasks.first?.title == "A")
precondition(priorSummary.posts?.first?.text == "U")
