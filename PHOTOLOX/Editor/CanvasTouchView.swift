import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Касания холста в режиме кисти: один палец рисует, два пальца приближают и двигают фото.
///
/// Сделано на UIKit: мазок должен начинаться сразу при касании, без порога сдвига, а при
/// втором пальце отменяться, потому что это было начало щипка. Жестами SwiftUI так не выйдет.
struct CanvasTouchView: UIViewRepresentable {
    enum DrawPhase {
        case began
        case moved
        case ended
        case cancelled
    }

    enum TransformPhase {
        case began(centroid: CGPoint)
        /// Центр между пальцами и во сколько раз изменилось расстояние между ними.
        case changed(centroid: CGPoint, scale: CGFloat)
        case ended
    }

    var onDraw: (DrawPhase, CGPoint) -> Void
    var onTransform: (TransformPhase) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true

        let coordinator = context.coordinator
        let draw = DrawGestureRecognizer(target: coordinator, action: #selector(Coordinator.draw(_:)))
        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.transform(_:)))
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.transform(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        for recognizer in [draw, pinch, pan] as [UIGestureRecognizer] {
            recognizer.delegate = coordinator
            view.addGestureRecognizer(recognizer)
        }
        coordinator.transformRecognizers = [pinch, pan]
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: CanvasTouchView
        var transformRecognizers: [UIGestureRecognizer] = []
        private var startDistance: CGFloat?

        init(_ parent: CanvasTouchView) {
            self.parent = parent
        }

        @objc func draw(_ recognizer: DrawGestureRecognizer) {
            let point = recognizer.location(in: recognizer.view)
            switch recognizer.state {
            case .began: parent.onDraw(.began, point)
            case .changed: parent.onDraw(.moved, point)
            case .ended: parent.onDraw(.ended, point)
            case .cancelled, .failed: parent.onDraw(.cancelled, point)
            default: break
            }
        }

        /// Щипок и сдвиг двумя пальцами считаются по самим касаниям: так фото идёт за пальцами,
        /// даже если пальцы только сдвигают его, не разводясь.
        @objc func transform(_ recognizer: UIGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed:
                guard let view = recognizer.view, recognizer.numberOfTouches >= 2 else { return }
                let a = recognizer.location(ofTouch: 0, in: view)
                let b = recognizer.location(ofTouch: 1, in: view)
                let centroid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                let distance = max(hypot(a.x - b.x, a.y - b.y), 1)
                if let startDistance {
                    parent.onTransform(.changed(centroid: centroid, scale: distance / startDistance))
                } else {
                    startDistance = distance
                    parent.onTransform(.began(centroid: centroid))
                }
            case .ended, .cancelled, .failed:
                let othersActive = transformRecognizers.contains {
                    $0 !== recognizer && ($0.state == .began || $0.state == .changed)
                }
                guard startDistance != nil, !othersActive else { return }
                startDistance = nil
                parent.onTransform(.ended)
            default:
                break
            }
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

/// Мазок одним пальцем: начинается сразу при касании и отменяется, если коснулся второй палец.
final class DrawGestureRecognizer: UIGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        switch state {
        case .possible:
            let count = event.allTouches?.filter { $0.view === view }.count ?? touches.count
            state = count == 1 ? .began : .failed
        case .began, .changed:
            state = .cancelled
        default:
            break
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if state == .began || state == .changed {
            state = .ended
        } else if state == .possible {
            state = .failed
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        state = state == .possible ? .failed : .cancelled
    }
}
