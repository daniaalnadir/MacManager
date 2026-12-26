import Foundation
import Testing

@testable import MacManager

@Test func feedbackRequiresTitleAndDetails() {
  var draft = FeedbackDraft()
  #expect(draft.issueURL() == nil)
  draft.title = "  "
  draft.details = "Details"
  #expect(!draft.valid)
  draft.title = "Summary"
  draft.details = "\n "
  #expect(!draft.valid)
  draft.title = String(repeating: "a", count: 201)
  draft.details = "Details"
  #expect(!draft.valid)
}

@Test func feedbackLinkOnlyIncludesEnteredText() throws {
  for category in FeedbackDraft.Category.allCases {
    let draft = FeedbackDraft(
      category: category, title: "C++ & RAM #1", details: "a=2&labels=bug\nCPU + GPU? 100% 🖥")
    let url = try #require(draft.issueURL())
    #expect(url.scheme == "https")
    #expect(url.host == "github.com")
    #expect(url.path == "/daniaalnadir/MacManager/issues/new")
    #expect(!url.absoluteString.contains("+"))
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    #expect(
      items == [
        URLQueryItem(name: "title", value: "[\(category.rawValue)] C++ & RAM #1"),
        URLQueryItem(name: "body", value: draft.details),
      ])
  }
}

@Test func versionSharingAndLongFeedback() throws {
  var draft = FeedbackDraft(title: "Title", details: "Example", includeVersions: true)
  #expect(draft.issueBody.hasSuffix(draft.versions))
  draft.details = String(repeating: "🖥", count: 500)
  #expect(draft.issueURL() == nil)
  let url = try #require(draft.issueURL(includeBody: false))
  #expect(!url.absoluteString.contains("body="))
  #expect(draft.issueBody.hasPrefix(draft.details))
}
