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
  var titleCount: Int { summary.count }
  var titleError: String? {
    if summary.isEmpty { return "Enter a title." }
    if titleCount > 200 {
      return titleCount == 201
        ? "Remove one character from the title."
        : "Shorten the title by \(titleCount-200) characters."
    }
    return nil
  }
  var detailsError: String? {
    details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? "Describe your feedback." : nil
  }
  var valid: Bool { titleError == nil && detailsError == nil }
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

  private func validation(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(
      .primary
    ).accessibilityElement(children: .combine)
  }
  var body: some View {
    let link = draft.issueURL()
    let longReport = draft.valid && link == nil
    VStack(alignment: .leading, spacing: 14) {
      Text("You’ll review your draft on GitHub before publishing it as a public issue.")
        .foregroundStyle(Color.supportingText)
      VStack(alignment: .leading, spacing: 7) {
        Text("Type").font(.headline)
        Picker("Type", selection: $draft.category) {
          ForEach(FeedbackDraft.Category.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
      }
      VStack(alignment: .leading, spacing: 7) {
        HStack {
          Text("Title (required)").font(.headline)
          Spacer()
          Text("\(draft.titleCount)/200").monospacedDigit()
            .foregroundStyle(draft.titleCount > 200 ? Color.primary : Color.supportingText)
        }
        TextField(
          "Summarize your feedback", text: $draft.title,
          prompt: Text("Summarize your feedback").foregroundColor(.supportingText)
        )
        .textFieldStyle(.roundedBorder).controlSize(.large).accessibilityLabel("Title, required")
        if !draft.title.isEmpty, let error = draft.titleError { validation(error) }
      }
      VStack(alignment: .leading, spacing: 7) {
        Text("Details (required)").font(.headline)
        TextEditor(text: $draft.details)
          .font(.body).scrollContentBackground(.hidden)
          .padding(8).frame(minHeight: 110, maxHeight: 360)
          .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
          .overlay(RoundedRectangle(cornerRadius: 9).stroke(.quaternary))
          .overlay(alignment: .topLeading) {
            if draft.details.isEmpty {
              Text(draft.category.prompt).foregroundStyle(Color.supportingText).padding(
                .horizontal, 13
              )
              .padding(.top, 9).allowsHitTesting(false)
            }
          }.accessibilityLabel("Feedback details, required").accessibilityHint(
            draft.category.prompt)
        if !draft.details.isEmpty, let error = draft.detailsError { validation(error) }
      }
      Toggle("Include versions  ·  " + draft.versions, isOn: $draft.includeVersions)
      Label(
        "Leave out passwords, personal information and private logs. Your process list and history stay on this Mac.",
        systemImage: "lock"
      )
      .foregroundStyle(Color.supportingText).fixedSize(horizontal: false, vertical: true)
      if longReport {
        Text(
          "This report is too long for a link. Copy the details and paste them into the issue on GitHub."
        ).foregroundStyle(.primary)
      }
      Divider()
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
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
