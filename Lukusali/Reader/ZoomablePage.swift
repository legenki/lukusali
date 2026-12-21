#if os(iOS)
import SwiftUI
import UIKit

/// One page image that zooms where the fingers pinch (1×–5×), pans anywhere when zoomed,
/// and zooms to 2.5× around a double tap. Taps report a point normalized to the visible page frame.
struct ZoomablePageView: UIViewRepresentable {
    let image: CGImage
    /// Pages scrolled away return to the whole page.
    let isCurrent: Bool
    var onTap: (CGPoint) -> Void
    var onZoomChange: (CGFloat) -> Void
    /// The zoom scale and the view's long side in pixels, when a pinch or double tap ends.
    var onZoomEnd: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PageScrollView {
        let view = PageScrollView()
        view.delegate = context.coordinator
        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        view.addGestureRecognizer(double)
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTap(_:)))
        single.require(toFail: double)
        view.addGestureRecognizer(single)
        view.setImage(image)
        return view
    }

    func updateUIView(_ view: PageScrollView, context: Context) {
        context.coordinator.parent = self
        view.setImage(image)
        if !isCurrent && view.zoomScale != 1 { view.setZoomScale(1, animated: false) }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: ZoomablePageView
        init(_ parent: ZoomablePageView) { self.parent = parent }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { (scrollView as? PageScrollView)?.imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? PageScrollView)?.centerContent()
            parent.onZoomChange(scrollView.zoomScale)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            let longSide = max(scrollView.bounds.width, scrollView.bounds.height) * scrollView.traitCollection.displayScale
            parent.onZoomEnd(scale, longSide)
        }

        @objc func singleTap(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? UIScrollView else { return }
            // The location is in content coordinates; the bounds origin is the visible corner.
            let p = g.location(in: view)
            let visible = CGPoint(x: p.x - view.bounds.minX, y: p.y - view.bounds.minY)
            parent.onTap(CGPoint(x: visible.x / max(1, view.bounds.width), y: visible.y / max(1, view.bounds.height)))
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? PageScrollView else { return }
            if view.zoomScale > 1.01 {
                view.setZoomScale(1, animated: true)
            } else {
                // A rect in the image view's own coordinates; zoom(to:) fits it, giving 2.5×.
                let p = g.location(in: view.imageView)
                let size = CGSize(width: view.bounds.width / 2.5, height: view.bounds.height / 2.5)
                view.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}

/// A scroll view that fits its image, keeps it centered, and lets horizontal swipes through to the
/// page scroller when the page is whole or already at the edge in the swipe direction.
final class PageScrollView: UIScrollView {
    let imageView = UIImageView()
    private var fittedSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        minimumZoomScale = 1
        maximumZoomScale = 5
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        backgroundColor = .clear
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows `image`. A sharper render of the same page (same shape) keeps the current zoom and
    /// position: the image view's frame stays as it is and only its pixels change.
    func setImage(_ image: CGImage) {
        guard imageView.image?.cgImage !== image else { return }
        let old = imageView.image?.size
        imageView.image = UIImage(cgImage: image)
        let new = imageView.image?.size ?? .zero
        let sameShape = old.map { abs($0.width / max(1, $0.height) - new.width / max(1, new.height)) < 0.01 } ?? false
        if !sameShape { fittedSize = .zero; setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != fittedSize && zoomScale == 1 { fit() }
        centerContent()
    }

    private func fit() {
        guard let size = imageView.image?.size, size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        fittedSize = bounds.size
        let s = min(bounds.width / size.width, bounds.height / size.height)
        imageView.frame = CGRect(x: 0, y: 0, width: size.width * s, height: size.height * s)
        contentSize = imageView.frame.size
    }

    func centerContent() {
        let dx = max(0, (bounds.width - contentSize.width) / 2)
        let dy = max(0, (bounds.height - contentSize.height) / 2)
        let inset = UIEdgeInsets(top: dy, left: dx, bottom: dy, right: dx)
        if contentInset != inset { contentInset = inset }
    }

    /// The pan starts only on a zoomed page, and not for a horizontal swipe toward an edge the page
    /// already touches; then the page scroller behind takes the swipe and turns the page.
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === panGestureRecognizer else { return super.gestureRecognizerShouldBegin(g) }
        if zoomScale <= 1.01 { return false }
        var v = panGestureRecognizer.velocity(in: self)
        if hypot(v.x, v.y) < 1 { v = panGestureRecognizer.translation(in: self) }
        guard abs(v.x) > abs(v.y) else { return true }
        let atLeft = contentOffset.x <= -contentInset.left + 1
        let atRight = contentOffset.x >= contentSize.width - bounds.width + contentInset.right - 1
        if (v.x > 0 && atLeft) || (v.x < 0 && atRight) { return false }
        return true
    }
}
#endif
