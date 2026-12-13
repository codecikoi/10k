import SwiftUI
import UIKit

/// Жесты строки ползунка: горизонтальное протягивание и двойной тап.
///
/// Сделано на UIKit, а не на `DragGesture`: в iOS 18+ жест SwiftUI на содержимом `ScrollView`
/// забирает и вертикальный свайп, и панель с ползунками перестаёт прокручиваться. Здесь
/// протягивание начинается только при горизонтальном движении, а вертикальное сразу уходит
/// прокрутке.
struct SliderGestureArea: UIViewRepresentable {
    /// Сдвиг пальца по горизонтали от точки касания.
    var onChanged: (CGFloat) -> Void
    var onEnded: () -> Void
    var onDoubleTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap))
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: SliderGestureArea

        init(_ parent: SliderGestureArea) {
            self.parent = parent
        }

        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed:
                parent.onChanged(recognizer.translation(in: recognizer.view).x)
            case .ended, .cancelled, .failed:
                parent.onEnded()
            default:
                break
            }
        }

        @objc func doubleTap() {
            parent.onDoubleTap()
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        /// Прокрутка ждёт, пока протягивание не откажется. При вертикальном свайпе это происходит
        /// сразу, при горизонтальном панель не дёргается вверх-вниз.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            recognizer is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
