import SwiftUI
import UIKit
import WebKit

struct CommonKnowledgeView: View {
    @Environment(\.openURL) private var openURL
    @State private var phase = CommonKnowledgeWebView.Phase.loading
    @State private var reloadID = UUID()

    private static let siteURL = URL(string: "https://zhixu-review.bao19960712.chatgpt.site/")!
    private static let embeddedURL = siteURL.appending(queryItems: [URLQueryItem(name: "inApp", value: "1")])

    var body: some View {
        CommonKnowledgeWebView(url: Self.embeddedURL, phase: $phase, reloadID: reloadID)
            .overlay {
                switch phase {
                case .loading:
                    ProgressView("正在打开常识知识…")
                        .padding(16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppTheme.controlRadius))
                        .allowsHitTesting(false)
                case .failed:
                    VStack(spacing: 12) {
                        NativeStatusCard(
                            title: "暂时无法打开常识知识",
                            detail: "请检查网络后重试，也可以用系统浏览器打开。",
                            systemImage: "wifi.exclamationmark",
                            color: AppTheme.warning
                        )
                        Button("重新加载", action: reload)
                            .buttonStyle(NativePrimaryButtonStyle())
                            .frame(maxWidth: 220)
                    }
                    .frame(maxWidth: 400)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppTheme.groupedBackground)
                case .ready:
                    EmptyView()
                }
            }
            .background(AppTheme.groupedBackground)
            .navigationTitle("常识知识")
            .navigationBarTitleDisplayMode(.inline)
            .secondaryPageTabBarHidden()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("刷新", systemImage: "arrow.clockwise", action: reload)
                        Button("在浏览器打开", systemImage: "safari") { openURL(Self.siteURL) }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .accessibilityLabel("网页操作")
                    }
                }
            }
    }

    private func reload() {
        phase = .loading
        reloadID = UUID()
    }
}

private struct CommonKnowledgeWebView: UIViewRepresentable {
    enum Phase { case loading, ready, failed }

    let url: URL
    @Binding var phase: Phase
    let reloadID: UUID

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url, phase: $phase, reloadID: reloadID)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.reloadID != reloadID else { return }
        context.coordinator.reloadID = reloadID
        if webView.url == nil {
            webView.load(URLRequest(url: url))
        } else {
            webView.reload()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let url: URL
        @Binding var phase: Phase
        var reloadID: UUID

        init(url: URL, phase: Binding<Phase>, reloadID: UUID) {
            self.url = url
            _phase = phase
            self.reloadID = reloadID
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { phase = .ready }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            showFailure(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            showFailure(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { phase = .failed }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            guard navigationAction.targetFrame == nil, let destination = navigationAction.request.url else { return nil }
            if destination.host == url.host {
                webView.load(navigationAction.request)
            } else if destination.scheme == "https" || destination.scheme == "http" {
                UIApplication.shared.open(destination)
            }
            return nil
        }

        private func showFailure(_ error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            phase = .failed
        }
    }
}
