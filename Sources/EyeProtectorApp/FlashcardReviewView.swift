import AnkiCore
import SwiftUI
import WebKit

/// Shows one flashcard at a time with its grading buttons.
struct FlashcardReviewView: View {
    let model: FlashcardReviewModel

    private static let grades: [(title: String, ease: Int)] = [
        ("Again", 1), ("Hard", 2), ("Good", 3), ("Easy", 4),
    ]

    private func isShowingAnswer(_ state: FlashcardSession.State) -> Bool {
        if case .showingAnswer = state { return true }
        return false
    }

    var body: some View {
        if let editor = model.editor {
            CardEditorView(editor: editor)
        } else {
            reviewBody
        }
    }

    private var reviewBody: some View {
        VStack(spacing: 20) {
            Text(model.progressText)
                .font(.system(size: 14))
                .monospacedDigit()
                .foregroundStyle(.secondary)

            if let state = model.session?.state {
                switch state {
                case .showingQuestion(let card), .showingAnswer(let card):
                    // One web view for both sides, so it is updated in place.
                    CardWebView(card: card, html: isShowingAnswer(state) ? card.answer : card.question)
                default:
                    EmptyView()
                }
                switch state {
                case .showingQuestion:
                    Button("Show answer", action: model.revealAnswer)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.space, modifiers: [])
                case .showingAnswer:
                    HStack(spacing: 12) {
                        ForEach(Self.grades, id: \.ease) { grade in
                            Button("\(grade.title) (\(grade.ease))") {
                                model.grade(ease: grade.ease)
                            }
                            .keyboardShortcut(KeyEquivalent(Character("\(grade.ease)")), modifiers: [])
                        }
                    }
                    .controlSize(.large)
                case .finished:
                    EmptyView()
                }
                if state != .finished {
                    Button("Edit (E)", action: model.startEditing)
                        .buttonStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .keyboardShortcut("e", modifiers: [])
                }
            }
        }
        .padding(40)
        .frame(maxWidth: 900)
    }
}

/// Compiles the remote-content block list once and shares it.
@MainActor
private enum RemoteContentBlocker {
    private static let encodedRules =
        #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
    private static var compileTask: Task<WKContentRuleList?, Never>?

    /// Nil when the list cannot be built; callers must then not load remote-capable HTML.
    static func getRuleList() async -> WKContentRuleList? {
        if let compileTask { return await compileTask.value }
        let task = Task { @MainActor () -> WKContentRuleList? in
            let store = WKContentRuleListStore.default()
            if let existing = try? await store?.contentRuleList(forIdentifier: "BlockRemote-v1") {
                return existing
            }
            return try? await store?.compileContentRuleList(
                forIdentifier: "BlockRemote-v1",
                encodedContentRuleList: encodedRules
            )
        }
        compileTask = task
        return await task.value
    }
}

/// Renders card HTML on a dark background, with scripts and navigation off.
/// If remote content cannot be blocked, only the card's text is shown.
private struct CardWebView: NSViewRepresentable {
    let card: AnkiCard
    let html: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.webView = webView
        Task { @MainActor in
            let ruleList = await RemoteContentBlocker.getRuleList()
            if let ruleList { webView.configuration.userContentController.add(ruleList) }
            context.coordinator.markReady(isBlockingRemote: ruleList != nil)
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.show(css: card.css, html: html)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var webView: WKWebView?
        private var pendingCss = ""
        private var pendingHtml = ""
        private var lastDocument = ""
        private var isReady = false
        private var isBlockingRemote = false

        func show(css: String, html: String) {
            pendingCss = css
            pendingHtml = html
            loadIfReady()
        }

        func markReady(isBlockingRemote: Bool) {
            self.isBlockingRemote = isBlockingRemote
            isReady = true
            loadIfReady()
        }

        private func loadIfReady() {
            guard isReady else { return }
            let document = Self.makeDocument(
                css: isBlockingRemote ? pendingCss : "",
                html: isBlockingRemote ? pendingHtml : makePlainText(of: pendingHtml)
            )
            guard document != lastDocument else { return }
            lastDocument = document
            webView?.loadHTMLString(document, baseURL: nil)
        }

        private static func makeDocument(css: String, html: String) -> String {
            """
            <html><head><meta charset="utf-8"><style>\(css.replacingOccurrences(of: "</", with: "<\\/"))</style>
            <style>
            html, body, .card { background: transparent !important; color: #f2f2f2 !important; }
            body { font-size: 24px; text-align: center; margin: 24px; }
            a { color: #8ab4ff !important; }
            </style></head><body><div class="card">\(html)</div></body></html>
            """
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            // Only the initial loadHTMLString load has no real URL.
            let url = navigationAction.request.url
            return url == nil || url?.absoluteString == "about:blank" ? .allow : .cancel
        }
    }
}
