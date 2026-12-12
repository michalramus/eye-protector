import AnkiCore
import SwiftUI
import WebKit

/// Shows one flashcard at a time with its grading buttons.
struct FlashcardReviewView: View {
    let model: FlashcardReviewModel

    private static let grades: [(title: String, ease: Int)] = [
        ("Again", 1), ("Hard", 2), ("Good", 3), ("Easy", 4),
    ]

    var body: some View {
        VStack(spacing: 20) {
            Text(model.progressText)
                .font(.system(size: 14))
                .monospacedDigit()
                .foregroundStyle(.secondary)

            if let state = model.session?.state {
                switch state {
                case .showingQuestion(let card):
                    CardWebView(card: card, html: card.question)
                    Button("Show answer", action: model.revealAnswer)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.space, modifiers: [])
                case .showingAnswer(let card):
                    CardWebView(card: card, html: card.answer)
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
            }
        }
        .padding(40)
        .frame(maxWidth: 900)
    }
}

/// Renders card HTML on a dark background, with scripts and navigation off.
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
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let document = """
            <html><head><meta charset="utf-8"><style>\(card.css)</style>
            <style>
            html, body, .card { background: transparent !important; color: #f2f2f2 !important; }
            body { font-size: 24px; text-align: center; margin: 24px; }
            a { color: #8ab4ff !important; }
            </style></head><body><div class="card">\(html)</div></body></html>
            """
        guard context.coordinator.lastDocument != document else { return }
        context.coordinator.lastDocument = document
        webView.loadHTMLString(document, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastDocument = ""

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            navigationAction.navigationType == .other ? .allow : .cancel
        }
    }
}
