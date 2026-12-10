import UIKit
import WebKit

/// Double-tap to zoom into a comic page, and double-tap again to zoom back out.
///
/// Readium shows comic pages in a web view whose scroll view already supports
/// pinch-zooming; this zooms that scroll view around the tapped point.
@MainActor
final class ComicZoom: NSObject, UIGestureRecognizerDelegate {
    /// How far a double tap zooms in.
    static let zoomScale: CGFloat = 2.5

    /// Called on a double tap, so a pending single-tap action can be cancelled.
    var onDoubleTap: (() -> Void)?

    private weak var hostView: UIView?

    func attach(to view: UIView) {
        hostView = view
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(didDoubleTap(_:)))
        recognizer.numberOfTapsRequired = 2
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = self
        view.addGestureRecognizer(recognizer)
    }

    /// Whether the page currently shown is zoomed in.
    var isZoomed: Bool {
        guard let scrollView = visibleScrollView() else { return false }
        return scrollView.zoomScale > scrollView.minimumZoomScale + 0.01
    }

    @objc private func didDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard let hostView, let scrollView = visibleScrollView(at: recognizer.location(in: hostView)) else { return }
        onDoubleTap?()
        if scrollView.zoomScale > scrollView.minimumZoomScale + 0.01 {
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
            return
        }
        // Zoom so the tapped point stays under the finger.
        let point = recognizer.location(in: scrollView.subviews.first ?? scrollView)
        let target = min(Self.zoomScale * scrollView.zoomScale, max(scrollView.maximumZoomScale, Self.zoomScale))
        if scrollView.maximumZoomScale < target { scrollView.maximumZoomScale = target }
        let size = CGSize(width: scrollView.bounds.width / target, height: scrollView.bounds.height / target)
        let rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        scrollView.zoom(to: rect, animated: true)
    }

    /// The scroll view of the web view on screen (Readium keeps neighbouring
    /// pages loaded off screen).
    private func visibleScrollView(at point: CGPoint? = nil) -> UIScrollView? {
        guard let hostView else { return nil }
        let center = point ?? CGPoint(x: hostView.bounds.midX, y: hostView.bounds.midY)
        let webViews = Self.webViews(in: hostView)
        let onScreen = webViews.first { web in
            web.window != nil && web.convert(web.bounds, to: hostView).contains(center)
        }
        return (onScreen ?? webViews.first { $0.window != nil })?.scrollView
    }

    private static func webViews(in view: UIView) -> [WKWebView] {
        if let web = view as? WKWebView { return [web] }
        return view.subviews.flatMap { webViews(in: $0) }
    }

    // Let the web view keep its own gestures (pinch, pan, page swipes).
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
