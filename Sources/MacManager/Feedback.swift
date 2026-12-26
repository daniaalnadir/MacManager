import SwiftUI

struct FeedbackDraft {
  enum Category: String, CaseIterable {
    case bug = "Bug report"
    case feature = "Feature request"
    case other = "General feedback"

    var prompt: String {
      switch self {
      case .bug: "What happened? Include the steps to reproduce it and what you expected."
      case .feature: "What would you like to do, and how would it help?"
      case .other: "What worked well, and what could we improve?"
      }
    }
  }

  static let issues = URL(string: "https://github.com/daniaalnadir/MacManager/issues")!
  static let newIssue = issues.appendingPathComponent("new")
  var category: Category = .bug
  var title = ""
  var details = ""
  var includeVersions = false

  private var summary: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
  var issueTitle: String { "[\(category.rawValue)] \(summary)" }
  var valid: Bool {
    !summary.isEmpty && summary.count <= 200
      && !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  var versions: String {
    let version =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
      ?? "development"
    let os = ProcessInfo.processInfo.operatingSystemVersion
    return "MacManager \(version) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
  }
  var issueBody: String {
    let text = details.trimmingCharacters(in: .whitespacesAndNewlines)
    return includeVersions ? text + "\n\n---\n" + versions : text
  }

  // GitHub interprets a literal '+' as a space in query parameters.
  func issueURL(includeBody: Bool = true) -> URL? {
    guard valid, var components = URLComponents(url: Self.newIssue, resolvingAgainstBaseURL: false)
    else { return nil }
    var fields = [URLQueryItem(name: "title", value: issueTitle)]
    if includeBody { fields.append(URLQueryItem(name: "body", value: issueBody)) }
    components.queryItems = fields
    components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(
      of: "+", with: "%2B")
    // Leave space for a sign-in redirect. Long reports use an explicit copy-and-paste path.
    guard let url = components.url, url.absoluteString.utf8.count <= 4000 else { return nil }
    return url
  }
}

struct FeedbackPage: View {
  @Binding var draft: FeedbackDraft
  @Environment(\.openURL) private var openURL
  @State private var openFailed = false
  @State private var copied = false
  @State private var confirmClear = false

  var body: some View {
    let link = draft.issueURL()
    let longReport = draft.valid && link == nil
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Label("Send feedback", systemImage: "bubble.left.and.bubble.right").font(.title2.bold())
        Spacer()
        Link("Browse existing issues ↗", destination: FeedbackDraft.issues)
      }
      Text(
        "Review your draft on GitHub, then select Create issue to publish it. You’ll need a GitHub account."
      )
      .foregroundStyle(.secondary)
      Picker("Type", selection: $draft.category) {
        ForEach(FeedbackDraft.Category.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented).frame(maxWidth: 500)
      VStack(alignment: .leading, spacing: 7) {
        HStack {
          Text("Title").font(.headline)
          Spacer()
          Text("\(draft.title.count)/200").monospacedDigit()
            .foregroundStyle(draft.title.count > 200 ? Color.red : Color.secondary)
        }
        TextField("Summarize your feedback", text: $draft.title)
          .textFieldStyle(.roundedBorder).controlSize(.large)
      }
      VStack(alignment: .leading, spacing: 7) {
        Text("Details").font(.headline)
        TextEditor(text: $draft.details)
          .font(.body).scrollContentBackground(.hidden)
          .padding(8).frame(minHeight: 110)
          .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
          .overlay(RoundedRectangle(cornerRadius: 9).stroke(.quaternary))
          .overlay(alignment: .topLeading) {
            if draft.details.isEmpty {
              Text(draft.category.prompt).foregroundStyle(.secondary).padding(.horizontal, 13)
                .padding(.top, 9).allowsHitTesting(false)
            }
          }.accessibilityLabel("Feedback details").accessibilityHint(draft.category.prompt)
      }
      Toggle("Include versions  ·  " + draft.versions, isOn: $draft.includeVersions)
      Label(
        "Issues are public. Leave out passwords, personal data and private logs. MacManager never attaches your process list or history.",
        systemImage: "globe"
      )
      .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if longReport {
        Text(
          "This report is too long for a link. Copy the details and paste them into the issue on GitHub."
        ).foregroundStyle(.orange)
      }
      HStack {
        Button("Clear draft…") { confirmClear = true }.disabled(
          draft.title.isEmpty && draft.details.isEmpty)
        Spacer()
        if longReport || openFailed {
          Button(copied ? "Copied" : "Copy details") {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(draft.issueBody, forType: .string)
          }
        }
        Button {
          guard let destination = link ?? draft.issueURL(includeBody: false) else { return }
          openURL(destination) { accepted in openFailed = !accepted }
        } label: {
          Label(
            longReport ? "Open GitHub with title" : "Review on GitHub",
            systemImage: "arrow.up.right.square")
        }.buttonStyle(.borderedProminent).disabled(!draft.valid)
      }.controlSize(.large)
      if openFailed {
        Text(
          "Couldn’t open the browser. Copy your details and visit github.com/daniaalnadir/MacManager/issues/new."
        ).foregroundStyle(.red)
      }
    }
    .padding(24).frame(maxWidth: 820).background(
      .background, in: RoundedRectangle(cornerRadius: 18)
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onChange(of: draft.issueBody) { copied = false }
    .alert("Clear this draft?", isPresented: $confirmClear) {
      Button("Cancel", role: .cancel) {}
      Button("Clear", role: .destructive) {
        draft = FeedbackDraft()
        openFailed = false
        copied = false
      }
    }
  }
}
