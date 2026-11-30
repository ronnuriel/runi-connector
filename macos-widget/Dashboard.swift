import AppKit
import SwiftUI

final class DashboardModel: ObservableObject {
  @Published var summary = Summary.read()
  @Published var working = false
  @Published var waitingForSignIn = false
  @Published var message: String?
  @Published var agentWarning: String?
  private var setupInput: FileHandle?

  func refresh() {
    guard !working, !waitingForSignIn else { return }
    working = true
    message = nil
    DispatchQueue.global(qos: .userInitiated).async {
      let ok = CourseHost.refresh()
      DispatchQueue.main.async {
        self.reloadCache()
        self.working = false
        if !ok { self.message = "הרענון נכשל. בדקו את חיבור האינטרנט ונסו שוב." }
      }
    }
  }

  func reloadCache() {
    let latest = Summary.read()
    if summary?.updated != latest?.updated || summary?.connected != latest?.connected {
      summary = latest
    }
  }

  func connect() {
    guard !working, !waitingForSignIn else { return }
    working = true
    message = nil
    DispatchQueue.global(qos: .userInitiated).async {
      let session = try? CourseHost.startSignIn()
      DispatchQueue.main.async {
        self.working = false
        guard let (url, input) = session else {
          self.message = "פתיחת ההתחברות נכשלה. נסו שוב."
          return
        }
        guard NSWorkspace.shared.open(url) else {
          input.closeFile()
          self.message = "לא ניתן לפתוח את דף ההתחברות בדפדפן."
          return
        }
        self.setupInput = input
        self.waitingForSignIn = true
      }
    }
  }

  func finishSignIn() {
    setupInput?.closeFile()
    setupInput = nil
    waitingForSignIn = false
    refresh()
  }
}

struct Dashboard: View {
  @ObservedObject var model: DashboardModel
  @State private var now = Date()
  @State private var selectedCourseID: String?
  @State private var showingUpdates = false
  private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

  var body: some View {
    let activeTasks = (model.summary?.tasks ?? []).filter {
      ($0.due ?? .infinity) > now.timeIntervalSince1970
    }
    let courses = model.summary?.courses ?? []
    let course = courses.first { $0.id == selectedCourseID }
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Label("ההגשות שלי", systemImage: "books.vertical").font(.system(size: 25, weight: .bold))
        Spacer()
        if model.working { ProgressView().controlSize(.small).accessibilityLabel("טוען") }
        Button(action: model.refresh) { Label("רענון", systemImage: "arrow.clockwise") }
          .keyboardShortcut("r", modifiers: .command)
          .disabled(model.working || model.waitingForSignIn)
        Button(
          model.summary?.connected == true ? "ניהול חיבור" : "חיבור חשבון", action: model.connect
        )
        .disabled(model.working || model.waitingForSignIn)
      }.padding(.horizontal, 24).padding(.vertical, 18)
      Divider()
      HStack(spacing: 0) {
        if !courses.isEmpty {
          sidebar(courses, tasks: activeTasks)
          Divider()
        }
        detail(
          course: course, tasks: activeTasks.filter { course == nil || $0.courseID == course?.id }
        )
        .id(course?.id)
      }
      Divider()
      HStack {
        Image(systemName: "clock")
        if let summary = model.summary {
          Text("עודכן ב־" + formatted(summary.updated, "dd.MM · HH:mm"))
        } else {
          Text("טרם בוצע רענון")
        }
        Spacer()
        if model.summary?.connected == true {
          Label("Moodle מחובר", systemImage: "checkmark.circle")
        }
        Button("בדיקת עדכונים") { showingUpdates = true }
          .popover(isPresented: $showingUpdates) { UpdatePanel() }

      }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.vertical, 10)
    }
    .background(Color(nsColor: .windowBackgroundColor))
    .environment(\.locale, Locale(identifier: "he_IL"))
    .environment(\.layoutDirection, .rightToLeft)
    .onChange(of: courses.map(\.id)) { _, ids in
      if let selectedCourseID, !ids.contains(selectedCourseID) { self.selectedCourseID = nil }
    }
    .onReceive(tick) {
      now = $0
      model.reloadCache()
    }
  }

  private func sidebar(_ courses: [MoodleCourse], tasks: [TaskItem]) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("קורסים").font(.headline).foregroundStyle(.secondary)
        .padding(.horizontal, 14).padding(.top, 16)
      List(
        selection: Binding(
          get: { selectedCourseID ?? "all" },
          set: { selectedCourseID = $0 == "all" ? nil : $0 }
        )
      ) {
        Label("כל הקורסים", systemImage: "tray.full").badge(tasks.count).tag("all")
        Divider()
        ForEach(courses) { course in
          Text(verbatim: course.name).lineLimit(2).help(course.name)
            .badge(tasks.filter { $0.courseID == course.id }.count).tag(course.id)
        }
      }.listStyle(.sidebar)
    }.frame(width: 205)
  }

  private func detail(course: MoodleCourse?, tasks: [TaskItem]) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        if let course {
          VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: course.name).font(.title2.bold()).textSelection(.enabled)
            if let url = course.destination {
              Link("פתיחת הקורס ב־Moodle", destination: url)
            }
          }
        }
        if model.waitingForSignIn {
          VStack(alignment: .leading, spacing: 8) {
            Text("ההתחברות פתוחה בדפדפן").font(.headline)
            Text(
              "בסיום ההתחברות לרייכמן אפשר לחבר גם את Piazza או לדלג. לאחר מכן חזרו לכאן לרענון ההגשות."
            )
            Button("סיימתי, רענון הגשות", action: model.finishSignIn)
          }.padding().frame(maxWidth: .infinity, alignment: .leading).background(
            .quaternary, in: RoundedRectangle(cornerRadius: 12))
        }
        ForEach([model.agentWarning, model.message].compactMap { $0 }, id: \.self) { warning in
          Label(warning, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
        }
        if let first = tasks.first {
          nextDue(first)
          if tasks.count > 1 {
            Text("הגשות נוספות (\(tasks.count - 1))").font(.headline)
            VStack(alignment: .leading, spacing: 12) {
              ForEach(Array(tasks.dropFirst().enumerated()), id: \.offset) { index, item in
                if index > 0 { Divider() }
                HStack(spacing: 16) {
                  VStack(alignment: .leading, spacing: 5) {
                    taskTitle(item)
                    Text(verbatim: item.courseLine).font(.callout).foregroundStyle(.secondary)
                  }
                  Spacer()
                  if let due = item.due {
                    VStack(alignment: .trailing, spacing: 4) {
                      Text(remainingDays(until: due, at: now)).fontWeight(.semibold)
                      Text(formatted(due, "dd.MM · HH:mm")).foregroundStyle(.secondary)
                    }
                  } else {
                    Text("ללא מועד").foregroundStyle(.secondary)
                  }
                }
              }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
              .background(.background, in: RoundedRectangle(cornerRadius: 12))
          }
          let notes = (model.summary?.posts ?? []).filter { note in
            !note.question
              && tasks.contains {
                $0.title == note.task
                  && ($0.courseID == note.courseID
                    && (note.courseID != nil || $0.course == note.course))
              }
          }
          if !notes.isEmpty {
            Label("עדכוני Piazza", systemImage: "bubble.left.and.text.bubble.right").font(
              .headline)
            ForEach(Array(notes.prefix(3).enumerated()), id: \.offset) { _, note in
              VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: note.task + " · " + note.course).font(.subheadline).bold()
                Text(verbatim: note.text).textSelection(.enabled)
              }
            }
          }
        } else if model.summary?.connected == false {
          ContentUnavailableView(
            "חיבור ל־Moodle", systemImage: "person.crop.circle",
            description: Text("בחרו ״חיבור חשבון״ כדי לראות כאן את ההגשות שלכם."))
        } else if model.summary == nil {
          ContentUnavailableView(
            "ממתינים לנתוני הקורסים", systemImage: "calendar",
            description: Text("בהפעלה הראשונה יש לחבר את חשבון רייכמן."))
        } else {
          ContentUnavailableView(
            course == nil ? "אין הגשות קרובות" : "אין הגשות קרובות בקורס הזה",
            systemImage: "checkmark.circle")
        }
      }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func nextDue(_ item: TaskItem) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("ההגשה הקרובה", systemImage: "calendar").font(.subheadline.bold())
      taskTitle(item).font(.system(size: 24, weight: .bold))
      Text(verbatim: item.courseLine)
      Divider().overlay(.white.opacity(0.35))
      if let due = item.due {
        HStack {
          Text(remainingDays(until: due, at: now)).bold()
          Spacer()
          Text(formatted(due, "EEEE, d MMMM · HH:mm")).monospacedDigit()
        }
      } else {
        Text("ללא מועד")
      }
    }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
      .foregroundStyle(.white).background(
        Color(red: 0.13, green: 0.22, blue: 0.49), in: RoundedRectangle(cornerRadius: 14))
  }

  @ViewBuilder private func taskTitle(_ item: TaskItem) -> some View {
    if let url = item.destination {
      Link(destination: url) {
        HStack(spacing: 5) {
          Text(verbatim: item.title).fontWeight(.semibold)
          Image(systemName: "arrow.up.left").font(.caption)
        }
      }.buttonStyle(.plain).help("פתיחה ב־Moodle")
    } else {
      Text(verbatim: item.title).bold()
    }
  }
}

private struct UpdatePanel: View {
  enum CheckState {
    case checking, current
    case available(AppUpdate)
    case failed
  }

  @State private var state = CheckState.checking
  @State private var attempt = 0
  private let tag = Bundle.main.object(forInfoDictionaryKey: "WidgetReleaseTag") as? String ?? ""

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("עדכוני תוכנה").font(.headline)
      Text("גרסה מותקנת: " + String(tag.dropFirst("widget-v".count))).foregroundStyle(.secondary)
      switch state {
      case .checking:
        HStack {
          ProgressView().controlSize(.small)
          Text("בודק אם יש גרסה חדשה…")
        }
      case .current:
        Label("הגרסה שלך מעודכנת", systemImage: "checkmark.circle")
      case .available(let update):
        Text("גרסה זמינה: " + update.label).fontWeight(.semibold)
        if update.isUnsigned { Text("זהו מתקין בדיקה לא חתום.").foregroundStyle(.secondary) }
        Text("בסיום ההורדה יש לסגור את האפליקציה, לפתוח את המתקין ולהפעיל את האפליקציה מחדש.")
        Link("הורדת העדכון למק הזה", destination: update.installer).buttonStyle(.borderedProminent)
      case .failed:
        Text("לא ניתן לבדוק עדכונים כרגע.")
        Button("ניסיון נוסף") { attempt += 1 }
      }
    }
    .font(.body).padding(16).frame(width: 285, alignment: .leading)
    .environment(\.layoutDirection, .rightToLeft)
    .task(id: attempt) {
      state = .checking
      do {
        let update = try await AppUpdate.check(
          installedTag: tag, architecture: AppUpdate.architecture)
        try Task.checkCancellation()
        state = update.map(CheckState.available) ?? .current
      } catch {
        if !Task.isCancelled { state = .failed }
      }
    }
  }
}
