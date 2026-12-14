import CoreGraphics
import CoreImage
import os

/// Прямоугольник в пикселях кадра, отсчёт сверху вниз.
struct PixelRect: Hashable, Sendable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int
}

/// Где рисуется маска мазков: размер всего кадра и, если нужен только кусок (приближение),
/// этот кусок.
struct BrushGeometry: Hashable, Sendable {
    var frameWidth: Int
    var frameHeight: Int
    var crop: PixelRect?

    init(frame: CGSize, crop: PixelRect? = nil) {
        frameWidth = Int(frame.width.rounded())
        frameHeight = Int(frame.height.rounded())
        self.crop = crop
    }

    var area: PixelRect {
        crop ?? PixelRect(x: 0, y: 0, width: frameWidth, height: frameHeight)
    }

    /// Тот же кусок в координатах Core Image: начало внизу слева.
    var imageRect: CGRect {
        let area = area
        return CGRect(x: area.x, y: frameHeight - area.y - area.height, width: area.width, height: area.height)
    }
}

/// Мазки, сведённые к двум маскам. Для исходной маски m итог — min(max(m, lower), upper):
/// закрашенное поднимает нижнюю границу, стёртое опускает верхнюю. У области исходной маски нет,
/// её маска — просто `lower`.
struct BrushBounds: Sendable {
    let lower: CIImage
    /// `nil` — ничего не стирали, верхней границы нет. Так чаще всего и бывает, и вторая
    /// картинка не занимает память.
    let upper: CIImage?

    func applied(to mask: CIImage) -> CIImage {
        let raised = mask.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: lower])
        guard let upper else { return raised }
        return raised.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: upper])
    }

    /// Сколько памяти занимают плоские маски: по байту на пиксель.
    var byteCount: Int {
        let pixels = Int(lower.extent.width * lower.extent.height)
        return upper == nil ? pixels : pixels * 2
    }
}

/// Рисует маски из мазков. Законченные мазки сводятся в плоскую картинку и кэшируются, так что
/// во время рисования заново растеризуется только текущий мазок.
final class BrushRasterizer: Sendable {
    private struct Key: Hashable, Sendable {
        let strokes: Int
        let count: Int
        let geometry: BrushGeometry

        init(_ strokes: ArraySlice<BrushStroke>, _ geometry: BrushGeometry) {
            var hasher = Hasher()
            for stroke in strokes { hasher.combine(stroke) }
            self.strokes = hasher.finalize()
            count = strokes.count
            self.geometry = geometry
        }
    }

    /// Последние использованные маски. Ограничен объёмом: маска превью — около 3 МБ, так что
    /// влезают все области фото и для превью, и для приближенного куска.
    private struct Cache: Sendable {
        static let byteLimit = 160 << 20
        var entries: [Key: BrushBounds] = [:]
        var order: [Key] = []
        var byteCount = 0

        mutating func value(for key: Key) -> BrushBounds? {
            guard let value = entries[key] else { return nil }
            if let index = order.firstIndex(of: key) {
                order.remove(at: index)
                order.append(key)
            }
            return value
        }

        mutating func insert(_ bounds: BrushBounds, for key: Key) {
            // Приближенный кусок меняется с каждым сдвигом, и к старым кускам почти не
            // возвращаются. Хранятся маски только последнего куска: иначе при сдвиге кэш
            // забивается ими и вытесняет маски превью.
            if key.geometry.crop != nil {
                let stale = order.filter { $0.geometry.crop != nil && $0.geometry != key.geometry }
                for old in stale {
                    byteCount -= entries.removeValue(forKey: old)?.byteCount ?? 0
                }
                if !stale.isEmpty { order.removeAll { $0.geometry.crop != nil && $0.geometry != key.geometry } }
            }
            if let old = entries.updateValue(bounds, forKey: key) {
                byteCount -= old.byteCount
            } else {
                order.append(key)
            }
            byteCount += bounds.byteCount
            while byteCount > Cache.byteLimit, order.count > 1 {
                let oldest = order.removeFirst()
                byteCount -= entries.removeValue(forKey: oldest)?.byteCount ?? 0
            }
        }
    }

    private let context: CIContext
    private let cache = OSAllocatedUnfairLock(initialState: Cache())

    init(context: CIContext) {
        self.context = context
    }

    /// Маска для показа на экране, из кэша. Если последний мазок ещё рисуют (`isDrawing`),
    /// из кэша берётся всё, кроме него, а он сам рисуется заново на каждом кадре.
    func bounds(of mask: BrushMask, in geometry: BrushGeometry, isDrawing: Bool = false) -> BrushBounds? {
        guard !mask.isEmpty else { return nil }
        guard isDrawing else { return settled(mask.strokes[...], in: geometry) }
        let prefix = mask.strokes.dropLast()
        let base = prefix.isEmpty ? nil : settled(prefix, in: geometry)
        return combine(mask.strokes.suffix(1), onto: base, in: geometry)
    }

    /// Маска для сохранения в полном разрешении: плоская и мимо кэша, чтобы не держать
    /// в памяти большие картинки.
    func exportBounds(of mask: BrushMask, in geometry: BrushGeometry) -> BrushBounds? {
        guard !mask.isEmpty else { return nil }
        return flatten(combine(mask.strokes[...], onto: nil, in: geometry), in: geometry)
    }

    private func settled(_ strokes: ArraySlice<BrushStroke>, in geometry: BrushGeometry) -> BrushBounds {
        let key = Key(strokes, geometry)
        if let hit = cache.withLock({ $0.value(for: key) }) { return hit }
        // Обычно в кэше уже есть всё, кроме только что законченного мазка.
        let shorter = strokes.dropLast()
        let previous = shorter.isEmpty ? nil : cache.withLock { $0.value(for: Key(shorter, geometry)) }
        let combined = previous.map { combine(strokes.suffix(1), onto: $0, in: geometry) }
            ?? combine(strokes, onto: nil, in: geometry)
        let flat = flatten(combined, in: geometry)
        cache.withLock { $0.insert(flat, for: key) }
        return flat
    }

    private func combine(_ strokes: ArraySlice<BrushStroke>, onto base: BrushBounds?, in geometry: BrushGeometry) -> BrushBounds {
        let rect = geometry.imageRect
        var lower = base?.lower ?? CIImage(color: .black).cropped(to: rect)
        var upper = base?.upper
        // Подряд идущие мазки одного вида рисуются одним слоем.
        var start = strokes.startIndex
        while start < strokes.endIndex {
            let first = strokes[start]
            var end = start + 1
            while end < strokes.endIndex, strokes[end].erases == first.erases, strokes[end].isSoft == first.isSoft {
                end += 1
            }
            let layer = rasterize(strokes[start..<end], soft: first.isSoft, in: geometry)
            if first.erases {
                let kept = layer.applyingFilter("CIColorInvert")
                let ceiling = upper ?? CIImage(color: .white).cropped(to: rect)
                lower = lower.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: kept])
                upper = ceiling.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: kept])
            } else {
                lower = lower.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: layer])
                upper = upper?.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: layer])
            }
            start = end
        }
        return BrushBounds(lower: lower.cropped(to: rect), upper: upper?.cropped(to: rect))
    }

    /// Размытие сильнее этого не нужно рисовать в полном масштабе: см. `rasterize`.
    private static let maxSigma: Double = 24

    /// Мазки одного вида в маску куска `geometry.area`: белое — закрашено. Мягкая кисть —
    /// тот же мазок поуже, размытый по Гауссу.
    ///
    /// Рисуется и размывается только прямоугольник вокруг мазков: пока ведут пальцем, мазок
    /// перерисовывается на каждом кадре, и холст размером со всё фото здесь главная трата.
    ///
    /// Широкий мягкий мазок рисуется в уменьшенном масштабе и потом растягивается: размытие
    /// всё равно стирает мелкие детали. Иначе при сильном приближении мазок, нарисованный
    /// издалека, растягивается в десятки тысяч пикселей вместе с запасом под размытие.
    private func rasterize(_ strokes: ArraySlice<BrushStroke>, soft: Bool, in geometry: BrushGeometry) -> CIImage {
        let black = CIImage(color: .black).cropped(to: geometry.imageRect)
        let longSide = Double(max(geometry.frameWidth, geometry.frameHeight))
        let maxRadius = (strokes.map(\.radius).max() ?? 0) * longSide
        let fullSigma = soft ? maxRadius * 0.3 : 0
        let scale = fullSigma > Self.maxSigma ? Self.maxSigma / fullSigma : 1
        let sigma = fullSigma * scale
        let pad = Int((sigma * 3).rounded(.up)) + 2

        // Дальше всё в пикселях уменьшенного холста.
        let frameWidth = Double(geometry.frameWidth) * scale
        let frameHeight = Double(geometry.frameHeight) * scale
        let area = geometry.area
        let areaLeft = Int((Double(area.x) * scale).rounded(.down))
        let areaTop = Int((Double(area.y) * scale).rounded(.down))
        let areaRight = Int((Double(area.x + area.width) * scale).rounded(.up))
        let areaBottom = Int((Double(area.y + area.height) * scale).rounded(.up))
        var paths: [(radius: Double, points: [CGPoint])] = []
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        for stroke in strokes where !stroke.points.isEmpty {
            let radius = stroke.radius * longSide * scale * (soft ? 0.7 : 1)
            let points = stroke.points.map { CGPoint(x: $0.x * frameWidth, y: $0.y * frameHeight) }
            for point in points {
                minX = min(minX, point.x - radius)
                minY = min(minY, point.y - radius)
                maxX = max(maxX, point.x + radius)
                maxY = max(maxY, point.y + radius)
            }
            paths.append((radius, points))
        }
        guard !paths.isEmpty else { return black }

        // Запас под размытие и с внешней стороны куска: тогда у его краёв мягкий мазок
        // размывается так же, как в середине.
        let left = max(Int((minX - Double(pad)).rounded(.down)), areaLeft - pad)
        let top = max(Int((minY - Double(pad)).rounded(.down)), areaTop - pad)
        let right = min(Int((maxX + Double(pad)).rounded(.up)), areaRight + pad)
        let bottom = min(Int((maxY + Double(pad)).rounded(.up)), areaBottom + pad)
        guard right > left, bottom > top else { return black }
        let width = right - left
        let height = bottom - top

        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.linearGray),
            let canvas = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        else {
            return black
        }
        canvas.setFillColor(gray: 0, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Отсчёт сверху вниз, начало в левом верхнем углу прямоугольника.
        canvas.translateBy(x: 0, y: CGFloat(height))
        canvas.scaleBy(x: 1, y: -1)
        canvas.translateBy(x: CGFloat(-left), y: CGFloat(-top))
        canvas.setStrokeColor(gray: 1, alpha: 1)
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.setLineCap(.round)
        canvas.setLineJoin(.round)

        for (radius, points) in paths {
            if points.count == 1, let point = points.first {
                canvas.fillEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
            } else {
                canvas.setLineWidth(radius * 2)
                canvas.beginPath()
                canvas.addLines(between: points)
                canvas.strokePath()
            }
        }

        guard let image = canvas.makeImage() else { return black }
        var layer = CIImage(cgImage: image)
        if sigma > 0.5 {
            layer = layer.applyingGaussianBlur(sigma: sigma).cropped(to: layer.extent)
        }
        // Из холста (начало внизу слева) на место в кадре, в полный масштаб.
        let placement = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
            .concatenating(CGAffineTransform(
                translationX: Double(left) / scale,
                y: Double(geometry.frameHeight) - Double(bottom) / scale
            ))
        return layer.transformed(by: placement).composited(over: black).cropped(to: geometry.imageRect)
    }

    private func flatten(_ bounds: BrushBounds, in geometry: BrushGeometry) -> BrushBounds {
        BrushBounds(lower: flatten(bounds.lower, in: geometry), upper: bounds.upper.map { flatten($0, in: geometry) })
    }

    private func flatten(_ image: CIImage, in geometry: BrushGeometry) -> CIImage {
        let rect = geometry.imageRect
        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.linearGray),
            let cgImage = context.createCGImage(image, from: rect, format: .L8, colorSpace: colorSpace)
        else {
            return image
        }
        return CIImage(cgImage: cgImage).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }
}
