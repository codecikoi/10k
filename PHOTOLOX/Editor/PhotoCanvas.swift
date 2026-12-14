import SwiftUI

/// Где фото лежит на экране при данном приближении и сдвиге.
struct CanvasLayout {
    let container: CGSize
    /// Фото целиком, вписанное в холст.
    let fitted: CGRect
    /// Фото с приближением и сдвигом: может быть больше холста.
    let displayed: CGRect

    init(container: CGSize, photoSize: CGSize, zoom: CGFloat, offset: CGSize) {
        self.container = container
        let scale = min(container.width / photoSize.width, container.height / photoSize.height)
        let size = CGSize(width: photoSize.width * scale, height: photoSize.height * scale)
        fitted = CGRect(
            x: (container.width - size.width) / 2,
            y: (container.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
        displayed = CGRect(
            x: container.width / 2 + offset.width - size.width * zoom / 2,
            y: container.height / 2 + offset.height - size.height * zoom / 2,
            width: size.width * zoom,
            height: size.height * zoom
        )
    }

    var center: CGPoint { CGPoint(x: container.width / 2, y: container.height / 2) }

    /// Точка экрана в долях от размера фото, начало в левом верхнем углу.
    func normalized(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: (point.x - displayed.minX) / displayed.width,
            y: (point.y - displayed.minY) / displayed.height
        )
    }

    /// Кусок фото, заданный в долях, на экране.
    func screenRect(for rect: CGRect) -> CGRect {
        CGRect(
            x: displayed.minX + rect.minX * displayed.width,
            y: displayed.minY + rect.minY * displayed.height,
            width: rect.width * displayed.width,
            height: rect.height * displayed.height
        )
    }

    /// Сдвиг, при котором фото не уезжает с холста дальше своего края.
    func clamped(_ offset: CGSize, zoom: CGFloat) -> CGSize {
        let excessX = max(0, (fitted.width * zoom - container.width) / 2)
        let excessY = max(0, (fitted.height * zoom - container.height) / 2)
        return CGSize(
            width: min(max(offset.width, -excessX), excessX),
            height: min(max(offset.height, -excessY), excessY)
        )
    }

    /// Видимый кусок фото, если на экране он крупнее превью и нужен резкий рендер из оригинала.
    func viewport(displayScale: CGFloat, previewWidth: CGFloat) -> Viewport? {
        guard displayed.width * displayScale > previewWidth * 1.1 else { return nil }
        let visible = displayed.intersection(CGRect(origin: .zero, size: container))
        guard !visible.isNull, visible.width >= 1, visible.height >= 1 else { return nil }
        let rect = CGRect(
            x: (visible.minX - displayed.minX) / displayed.width,
            y: (visible.minY - displayed.minY) / displayed.height,
            width: visible.width / displayed.width,
            height: visible.height / displayed.height
        )
        let pixelSize = CGSize(
            width: (visible.width * displayScale).rounded(),
            height: (visible.height * displayScale).rounded()
        )
        return Viewport(rect: rect, pixelSize: pixelSize)
    }
}

struct PhotoCanvas: View {
    @Bindable var model: EditorModel

    @Environment(\.displayScale) private var displayScale
    @State private var container: CGSize = .zero
    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var transformStart: TransformStart?
    @State private var dragStart: DragStart?
    @State private var touch: CGPoint?
    @State private var lastStrokePoint: CGPoint?
    @State private var pressTask: Task<Void, Never>?

    private struct TransformStart {
        let zoom: CGFloat
        let offset: CGSize
        let anchor: CGPoint
    }

    private struct DragStart {
        let offset: CGSize
        let translation: CGSize
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let layout {
                CanvasImages(
                    preview: model.renderedImage,
                    detail: zoom > 1 ? model.detail : nil,
                    displayed: layout.displayed
                )
            }
            if model.isLoading {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGSize.self, of: \.size) { size in
            container = size
            offset = layout?.clamped(offset, zoom: zoom) ?? offset
            #if DEBUG
            applyDemo()
            #endif
            reportViewport()
        }
        .clipped()
        .contentShape(Rectangle())
        .modifier(MoveGestures(
            isEnabled: !model.isDrawing,
            magnify: magnify,
            pan: pan,
            onDoubleTap: { withAnimation(.snappy) { resetZoom() } },
            onPressingChanged: pressChanged
        ))
        .overlay {
            if model.isDrawing {
                CanvasTouchView(onDraw: draw, onTransform: transform)
            }
        }
        .overlay(alignment: .topLeading) {
            if let touch, let layout {
                loupe(at: touch, layout: layout)
            }
        }
        .overlay(alignment: .top) {
            if model.showsOriginal {
                Text("Оригинал")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(.top, 10)
            }
        }
        .onChange(of: model.isDrawing) { _, isDrawing in
            if !isDrawing { touch = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Фото")
        .accessibilityIdentifier("canvas")
    }

    private var layout: CanvasLayout? {
        guard let photoSize = model.photoSize, container.width > 0, container.height > 0 else { return nil }
        return CanvasLayout(container: container, photoSize: photoSize, zoom: zoom, offset: offset)
    }

    /// Сколько пикселей экрана занимает пиксель оригинала при самом сильном приближении.
    /// 40 — на iPhone это квадратик около 13 точек: видно отдельные пиксели, и кисть ложится
    /// точно по краю.
    static let maxPixelMagnification: CGFloat = 40

    private var maxZoom: CGFloat {
        guard let layout, let photoSize = model.photoSize, layout.fitted.width > 0 else { return 6 }
        let actualPixels = photoSize.width / (layout.fitted.width * displayScale)
        return max(actualPixels * Self.maxPixelMagnification, 4)
    }

    /// Пиксель оригинала на экране крупнее пикселя экрана: превью тут уже сплошное мыло.
    private var isPastActualPixels: Bool {
        guard let layout, let photoSize = model.photoSize else { return false }
        return layout.displayed.width * displayScale > photoSize.width
    }

    /// Длинная сторона оригинала в пикселях.
    private var photoLongSide: CGFloat {
        model.photoSize.map { max($0.width, $0.height) } ?? 1
    }

    // MARK: - Приближение

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if transformStart == nil {
                    hideOriginal()
                    dragStart = nil
                    transformStart = TransformStart(zoom: zoom, offset: offset, anchor: value.startLocation)
                }
                applyTransform(centroid: value.startLocation, scale: value.magnification)
            }
            .onEnded { _ in
                finishTransform()
            }
    }

    private var pan: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                // Палец поехал — значит, это сдвиг, а не удержание. Само удержание при этом
                // не срывается, так что оригинал убирается здесь.
                hideOriginal()
                guard zoom > 1, transformStart == nil, let layout else { return }
                let start = dragStart ?? DragStart(offset: offset, translation: value.translation)
                dragStart = start
                offset = layout.clamped(CGSize(
                    width: start.offset.width + value.translation.width - start.translation.width,
                    height: start.offset.height + value.translation.height - start.translation.height
                ), zoom: zoom)
                reportLiveViewport()
            }
            .onEnded { _ in
                guard dragStart != nil else { return }
                dragStart = nil
                reportViewport()
            }
    }

    private func transform(_ phase: CanvasTouchView.TransformPhase) {
        switch phase {
        case .began(let centroid):
            transformStart = TransformStart(zoom: zoom, offset: offset, anchor: centroid)
        case .changed(let centroid, let scale):
            applyTransform(centroid: centroid, scale: scale)
        case .ended:
            finishTransform()
        }
    }

    /// Точка фото, которая была под пальцами в начале жеста, остаётся под пальцами.
    private func applyTransform(centroid: CGPoint, scale: CGFloat) {
        guard let start = transformStart, let layout else { return }
        let newZoom = min(max(start.zoom * scale, 1), maxZoom)
        let center = layout.center
        let anchorX = (start.anchor.x - center.x - start.offset.width) / start.zoom
        let anchorY = (start.anchor.y - center.y - start.offset.height) / start.zoom
        zoom = newZoom
        offset = layout.clamped(CGSize(
            width: centroid.x - center.x - anchorX * newZoom,
            height: centroid.y - center.y - anchorY * newZoom
        ), zoom: newZoom)
        reportLiveViewport()
    }

    private func finishTransform() {
        guard transformStart != nil else { return }
        transformStart = nil
        if zoom < 1.02 {
            withAnimation(.snappy) { resetZoom() }
        } else {
            reportViewport()
        }
    }

    private func resetZoom() {
        zoom = 1
        offset = .zero
        transformStart = nil
        dragStart = nil
        model.viewport = nil
    }

    private func reportViewport() {
        guard zoom > 1, let layout else {
            model.viewport = nil
            return
        }
        model.viewport = layout.viewport(displayScale: displayScale, previewWidth: model.previewWidth)
    }

    /// Во время жеста резкий кусок обычно ждёт, пока палец отпустят: под ним видно превью.
    /// Дальше 1:1 превью уже не годится, и кусок перерисовывается прямо на ходу. Он маленький
    /// в пикселях оригинала, так что это быстро; модель рисует только последний.
    private func reportLiveViewport() {
        guard isPastActualPixels else { return }
        reportViewport()
    }

    // MARK: - Рисование

    private func draw(_ phase: CanvasTouchView.DrawPhase, at point: CGPoint) {
        guard let layout else { return }
        switch phase {
        case .began:
            touch = point
            lastStrokePoint = point
            // Не тоньше пикселя оригинала: более тонкий мазок в сохранённом фото почти не виден.
            let radius = max(model.brush.size / 2 / max(layout.displayed.width, layout.displayed.height), 0.5 / photoLongSide)
            model.beginStroke(at: layout.normalized(point), radius: radius)
        case .moved:
            touch = point
            // Точки чаще полутора точек экрана мазку ничего не добавляют.
            if let last = lastStrokePoint, hypot(point.x - last.x, point.y - last.y) < 1.5 { return }
            lastStrokePoint = point
            model.continueStroke(to: layout.normalized(point))
        case .ended:
            if let last = lastStrokePoint, hypot(point.x - last.x, point.y - last.y) >= 0.5 {
                model.continueStroke(to: layout.normalized(point))
            }
            touch = nil
            lastStrokePoint = nil
            model.endStroke()
        case .cancelled:
            touch = nil
            lastStrokePoint = nil
            model.cancelStroke()
        }
    }

    /// Лупа в углу: показывает, что под пальцем, и не перекрывается им.
    private func loupe(at point: CGPoint, layout: CanvasLayout) -> some View {
        let size = Loupe.size
        let margin: CGFloat = 12
        let nearTopLeft = point.x < size + margin * 3 && point.y < size + margin * 3
        let x = nearTopLeft ? layout.container.width - size - margin : margin
        return Loupe(
            preview: model.renderedImage,
            detail: zoom > 1 ? model.detail : nil,
            displayed: layout.displayed,
            point: point,
            brushDiameter: max(model.brush.size, max(layout.displayed.width, layout.displayed.height) / photoLongSide)
        )
        .offset(x: x, y: margin)
        .allowsHitTesting(false)
    }

    private func pressChanged(_ isPressing: Bool) {
        pressTask?.cancel()
        guard isPressing else {
            model.showsOriginal = false
            return
        }
        pressTask = Task {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            model.showsOriginal = true
        }
    }

    private func hideOriginal() {
        pressTask?.cancel()
        pressTask = nil
        if model.showsOriginal { model.showsOriginal = false }
    }

    #if DEBUG
    /// Приближение и лупа из аргументов запуска: в симуляторе их не показать пальцем.
    private func applyDemo() {
        guard let photoSize = model.photoSize, layout != nil, let demo = DemoLaunch.canvas, !demo.isApplied else { return }
        demo.isApplied = true
        if let demoZoom = demo.zoom {
            zoom = min(demoZoom, maxZoom)
            let focus = demo.focus ?? CGPoint(x: 0.5, y: 0.5)
            let zoomed = CanvasLayout(container: container, photoSize: photoSize, zoom: zoom, offset: .zero)
            offset = zoomed.clamped(CGSize(
                width: (0.5 - focus.x) * zoomed.displayed.width,
                height: (0.5 - focus.y) * zoomed.displayed.height
            ), zoom: zoom)
        }
        if let point = demo.touch, let current = layout {
            touch = CGPoint(
                x: current.displayed.minX + point.x * current.displayed.width,
                y: current.displayed.minY + point.y * current.displayed.height
            )
        }
    }
    #endif
}

/// Превью и поверх него резкий кусок из оригинала, каждый на своём месте на фото.
private struct CanvasImages: View {
    let preview: CGImage?
    let detail: DetailImage?
    let displayed: CGRect

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let preview {
                Image(decorative: preview, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: displayed.width, height: displayed.height)
                    .position(x: displayed.midX, y: displayed.midY)
            }
            if let detail {
                let rect = CGRect(
                    x: displayed.minX + detail.rect.minX * displayed.width,
                    y: displayed.minY + detail.rect.minY * displayed.height,
                    width: detail.rect.width * displayed.width,
                    height: detail.rect.height * displayed.height
                )
                Image(decorative: detail.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
            }
        }
    }
}

private struct Loupe: View {
    static let size: CGFloat = 128
    static let magnification: CGFloat = 2

    let preview: CGImage?
    let detail: DetailImage?
    let displayed: CGRect
    let point: CGPoint
    let brushDiameter: CGFloat

    var body: some View {
        let half = Loupe.size / 2
        let scale = Loupe.magnification
        // Точка под пальцем — в центре лупы.
        let magnified = CGRect(
            x: (displayed.minX - point.x) * scale + half,
            y: (displayed.minY - point.y) * scale + half,
            width: displayed.width * scale,
            height: displayed.height * scale
        )
        CanvasImages(preview: preview, detail: detail, displayed: magnified)
            .frame(width: Loupe.size, height: Loupe.size, alignment: .topLeading)
            .background(Color.black)
            .overlay {
                Circle()
                    .stroke(Color.black.opacity(0.5), lineWidth: 3)
                    .overlay { Circle().stroke(Color.white, lineWidth: 1) }
                    .frame(width: brushDiameter * scale, height: brushDiameter * scale)
                Crosshair()
                    .stroke(Color.white, lineWidth: 1)
                    .shadow(color: .black.opacity(0.8), radius: 1)
                    .frame(width: 14, height: 14)
            }
            .clipShape(Circle())
            .overlay { Circle().strokeBorder(Color.white, lineWidth: 2) }
            .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
    }
}

private struct Crosshair: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// Жесты обычного режима: щипок, сдвиг приближенного фото, двойной тап и удержание для оригинала.
/// В режиме кисти их нет: касания забирает `CanvasTouchView`.
private struct MoveGestures<Magnify: Gesture, Pan: Gesture>: ViewModifier {
    let isEnabled: Bool
    let magnify: Magnify
    let pan: Pan
    let onDoubleTap: () -> Void
    let onPressingChanged: (Bool) -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .gesture(magnify.simultaneously(with: pan))
                .onTapGesture(count: 2, perform: onDoubleTap)
                .onLongPressGesture(minimumDuration: 0.25, maximumDistance: 8, perform: {}, onPressingChanged: onPressingChanged)
        } else {
            content
        }
    }
}
