import CoreImage
import Foundation
import ImageIO
import Metal
import os
import UniformTypeIdentifiers

struct LoadedPhoto: Sendable {
    let data: Data
    let preview: CIImage
    /// Оригинал в полном разрешении, уже раскодированный: из него рендерится приближенный кусок.
    let original: CIImage

    var pixelSize: CGSize { original.extent.size }
}

struct DetectedSubject: Sendable {
    let mask: SubjectMask
    let previews: [MaskEdge: CIImage]
}

/// Видимый на экране кусок фото при приближении.
struct Viewport: Equatable, Sendable {
    /// В долях от размера фото (0…1), начало в левом верхнем углу.
    var rect: CGRect
    /// Размер этого куска на экране в пикселях.
    var pixelSize: CGSize
}

/// Резкий рендер приближенного куска из оригинала.
struct DetailImage: Sendable {
    let image: CGImage
    let viewport: Viewport
    /// Какой кусок фото на самом деле в картинке: края `viewport.rect`, округлённые до пикселей.
    let rect: CGRect
}

struct RenderJob: Sendable {
    enum Highlight: Equatable, Sendable {
        case region(Region)
        case draft
    }

    /// Чей мазок сейчас ведут пальцем: его последний мазок рисуется заново на каждом кадре.
    enum Stroke: Equatable, Sendable {
        case draft
        case subjectCorrection
    }

    let photo: LoadedPhoto
    let subject: DetectedSubject?
    let edit: Edit
    /// Область, которую сейчас рисуют и настраивают: ещё не в `edit`.
    let draft: AreaEdit?
    let highlight: Highlight?
    let stroke: Stroke?
    let rendersPreview: Bool
    let viewport: Viewport?
}

struct RenderResult: Sendable {
    var preview: CGImage?
    var detail: DetailImage?
}

struct EncodedPhoto: Sendable {
    let data: Data
    let type: UTType
}

enum RendererError: Error {
    case metalUnavailable
    case unreadablePhoto
    case encodingFailed
}

final class PhotoRenderer: Sendable {
    static let previewDimension: CGFloat = 2048

    private struct DetailMaskKey: Hashable, Sendable {
        let mask: ObjectIdentifier
        let edge: MaskEdge
        let crop: PixelRect
    }

    private let context: CIContext
    private let develop: DevelopFilter
    private let brushes: BrushRasterizer
    /// Маска человека для приближенного куска: растягивать её по оригиналу на каждом кадре
    /// дорого, а пока рисуют, кусок не меняется.
    private let detailMask = OSAllocatedUnfairLock<(key: DetailMaskKey, image: CIImage)?>(initialState: nil)

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw RendererError.metalUnavailable }
        develop = try DevelopFilter(device: device)
        context = CIContext(mtlDevice: device, options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .workingFormat: CIFormat.RGBAh,
            .name: "PHOTOLOX",
        ])
        brushes = BrushRasterizer(context: context)
    }

    func loadPhoto(from data: Data) -> LoadedPhoto? {
        guard let original = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let extent = original.extent
        let scale = min(1, PhotoRenderer.previewDimension / max(extent.width, extent.height))
        let scaled = original
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
        let size = CGRect(x: 0, y: 0, width: floor(extent.width * scale), height: floor(extent.height * scale))
        let upright = original.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        guard
            let preview = cached(scaled.cropped(to: size), format: .RGBAh, colorSpace: CGColorSpace.extendedLinearSRGB),
            let decoded = cached(upright, format: .RGBA8, colorSpace: CGColorSpace.displayP3)
        else {
            return nil
        }
        return LoadedPhoto(data: data, preview: preview, original: decoded)
    }

    func detectSubject(in preview: CIImage) throws -> DetectedSubject? {
        // Маска сводится из нескольких один раз: дальше её растягивают для каждого куска
        // при приближении и для сохранения.
        guard
            let detected = try SubjectMasker.detect(in: preview),
            let flat = cached(detected.image, format: .Lh, colorSpace: CGColorSpace.linearGray)
        else {
            return nil
        }
        let mask = SubjectMask(kind: detected.kind, image: flat)
        guard let fitted = cached(mask.fitted(to: preview), format: .Lh, colorSpace: CGColorSpace.linearGray) else {
            return nil
        }
        let previews = MaskEdge.allCases.reduce(into: [MaskEdge: CIImage]()) { previews, edge in
            previews[edge] = cached(edge.apply(to: fitted), format: .Lh, colorSpace: CGColorSpace.linearGray)
        }
        guard previews.count == MaskEdge.allCases.count else { return nil }
        return DetectedSubject(mask: mask, previews: previews)
    }

    func render(_ job: RenderJob) -> RenderResult {
        var result = RenderResult()
        let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
        if job.rendersPreview {
            let source = job.photo.preview
            let geometry = BrushGeometry(frame: source.extent.size)
            let mask = job.subject?.previews[MaskEdge(for: job.edit)]
            let image = frame(source, subjectMask: mask, job: job, geometry: geometry)
            result.preview = context.createCGImage(image, from: source.extent, format: .RGBA8, colorSpace: displayP3)
        }
        if let viewport = job.viewport {
            result.detail = detail(viewport, job: job, colorSpace: displayP3)
        }
        return result
    }

    func export(_ photo: LoadedPhoto, subject: SubjectMask?, edit: Edit) throws -> EncodedPhoto {
        guard let decoded = CIImage(data: photo.data, options: [.applyOrientationProperty: true]) else {
            throw RendererError.unreadablePhoto
        }
        let original = decoded.transformed(by: CGAffineTransform(translationX: -decoded.extent.minX, y: -decoded.extent.minY))
        let needsMask = edit.separatesSubject
        let mask = needsMask ? subject.map { MaskEdge(for: edit).apply(to: $0.fitted(to: original)) } : nil
        let geometry = BrushGeometry(frame: original.extent.size)
        let output = compose(original, subjectMask: mask, edit: edit, draft: nil, geometry: geometry, masks: .export(brushes))
            .settingProperties(uprightProperties(of: decoded))
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)!
        let quality = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95]

        // JPEG, а не HEIC: так попросил пользователь. JPEG открывается везде, в том числе на Windows.
        // Display P3 и EXIF сохраняются, как у камеры iPhone в режиме «Наиболее совместимый».
        guard let jpeg = context.jpegRepresentation(of: output, colorSpace: colorSpace, options: quality) else {
            throw RendererError.encodingFailed
        }
        return EncodedPhoto(data: jpeg, type: .jpeg)
    }

    /// Приближенный кусок из оригинала, в размер экрана. Маски строятся только для этого куска.
    ///
    /// Дальше 1:1 кусок считается сразу в пикселях экрана, как будто фото во столько же раз
    /// больше: само фото растягивается плавно, а маски мазков рисуются в этом масштабе. Так край
    /// кисти остаётся чётким, даже когда пиксель фото занимает на экране десятки точек.
    private func detail(_ viewport: Viewport, job: RenderJob, colorSpace: CGColorSpace) -> DetailImage? {
        let original = job.photo.original
        let size = original.extent.size
        guard viewport.rect.width > 0, viewport.rect.height > 0 else { return nil }
        // Пикселей экрана на пиксель оригинала.
        let density = viewport.pixelSize.width / (viewport.rect.width * size.width)
        let magnifies = density > 1
        let frameSize = magnifies
            ? CGSize(width: (size.width * density).rounded(), height: (size.height * density).rounded())
            : size
        let left = max(0, Int((viewport.rect.minX * frameSize.width).rounded(.down)))
        let top = max(0, Int((viewport.rect.minY * frameSize.height).rounded(.down)))
        let right = min(Int(frameSize.width), Int((viewport.rect.maxX * frameSize.width).rounded(.up)))
        let bottom = min(Int(frameSize.height), Int((viewport.rect.maxY * frameSize.height).rounded(.up)))
        guard right > left, bottom > top else { return nil }
        let crop = PixelRect(x: left, y: top, width: right - left, height: bottom - top)
        let geometry = BrushGeometry(frame: frameSize, crop: crop)
        let rect = geometry.imageRect

        let source: CIImage
        var mask: CIImage?
        if magnifies {
            let scaleX = frameSize.width / size.width
            let scaleY = frameSize.height / size.height
            let scale = CGAffineTransform(scaleX: scaleX, y: scaleY)
            source = original.clampedToExtent().transformed(by: scale).cropped(to: rect)
            // Маска человека — в пикселях оригинала, как при сохранении, и растягивается вместе
            // с фото. Пиксель запаса с каждой стороны нужен для плавной растяжки у краёв.
            let pixelLeft = max(0, Int((Double(left) / scaleX).rounded(.down)) - 1)
            let pixelTop = max(0, Int((Double(top) / scaleY).rounded(.down)) - 1)
            let pixelRight = min(Int(size.width), Int((Double(right) / scaleX).rounded(.up)) + 1)
            let pixelBottom = min(Int(size.height), Int((Double(bottom) / scaleY).rounded(.up)) + 1)
            let pixels = PixelRect(x: pixelLeft, y: pixelTop, width: pixelRight - pixelLeft, height: pixelBottom - pixelTop)
            mask = job.subject.map {
                detailSubjectMask($0, edge: MaskEdge(for: job.edit), original: original, crop: pixels)
                    .clampedToExtent()
                    .transformed(by: scale)
                    .cropped(to: rect)
            }
        } else {
            source = original
            mask = job.subject.map { detailSubjectMask($0, edge: MaskEdge(for: job.edit), original: original, crop: crop) }
        }
        let image = frame(source, subjectMask: mask, job: job, geometry: geometry)

        let moved = image.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        let output = magnifies
            ? moved
            : moved.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: density, kCIInputAspectRatioKey: 1])
        let outputScale = magnifies ? 1 : density
        let outputRect = CGRect(
            x: 0,
            y: 0,
            width: max(1, (rect.width * outputScale).rounded()),
            height: max(1, (rect.height * outputScale).rounded())
        )
        guard let cgImage = context.createCGImage(output, from: outputRect, format: .RGBA8, colorSpace: colorSpace) else {
            return nil
        }
        let shown = CGRect(
            x: CGFloat(crop.x) / frameSize.width,
            y: CGFloat(crop.y) / frameSize.height,
            width: CGFloat(crop.width) / frameSize.width,
            height: CGFloat(crop.height) / frameSize.height
        )
        return DetailImage(image: cgImage, viewport: viewport, rect: shown)
    }

    /// Маска человека для куска оригинала `crop` (в его пикселях, отсчёт сверху).
    private func detailSubjectMask(_ subject: DetectedSubject, edge: MaskEdge, original: CIImage, crop: PixelRect) -> CIImage {
        let key = DetailMaskKey(mask: ObjectIdentifier(subject.mask.image), edge: edge, crop: crop)
        if let hit = detailMask.withLock({ $0?.key == key ? $0?.image : nil }) { return hit }
        let full = edge.apply(to: subject.mask.fitted(to: original))
        let rect = CGRect(
            x: crop.x,
            y: Int(original.extent.height) - crop.y - crop.height,
            width: crop.width,
            height: crop.height
        )
        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.linearGray),
            let cgImage = context.createCGImage(full, from: rect, format: .Lh, colorSpace: colorSpace)
        else {
            return full
        }
        let image = CIImage(cgImage: cgImage).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
        detailMask.withLock { $0 = (key, image) }
        return image
    }

    /// Кадр для экрана: правки плюс подсветка того, что сейчас выделяют.
    private func frame(_ source: CIImage, subjectMask: CIImage?, job: RenderJob, geometry: BrushGeometry) -> CIImage {
        let masks = BrushSource.screen(brushes, stroke: job.stroke)
        var image = compose(source, subjectMask: subjectMask, edit: job.edit, draft: job.draft, geometry: geometry, masks: masks)
        switch job.highlight {
        case .region(let region) where region != .photo:
            if let subjectMask {
                let mask = corrected(subjectMask, by: job.edit.subjectCorrection, geometry: geometry, masks: masks)
                image = highlight(region == .background ? mask.applyingFilter("CIColorInvert") : mask, over: image)
            }
        case .draft:
            if let draft = job.draft, let bounds = masks.bounds(of: draft.mask, kind: .draft, in: geometry) {
                image = highlight(bounds.lower, over: image)
            }
        default:
            break
        }
        return image
    }

    private func compose(
        _ source: CIImage,
        subjectMask: CIImage?,
        edit: Edit,
        draft: AreaEdit?,
        geometry: BrushGeometry,
        masks: BrushSource
    ) -> CIImage {
        var image = develop.apply(edit.photo, to: source)
        if let subjectMask, edit.separatesSubject {
            let mask = corrected(subjectMask, by: edit.subjectCorrection, geometry: geometry, masks: masks)
            let subject = develop.apply(edit.subject, to: image)
            let background = develop.apply(edit.background, to: image)
            image = subject.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: background,
                kCIInputMaskImageKey: mask,
            ])
        }
        // Области по порядку: каждая правит то, что получилось до неё.
        var areas = edit.areas.map { ($0, RenderJob.Stroke?.none) }
        if let draft { areas.append((draft, .draft)) }
        for (area, kind) in areas where !area.adjustments.isNeutral {
            guard let bounds = masks.bounds(of: area.mask, kind: kind, in: geometry) else { continue }
            image = develop.apply(area.adjustments, to: image).applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: image,
                kCIInputMaskImageKey: bounds.lower,
            ])
        }
        return image
    }

    private func corrected(_ mask: CIImage, by correction: BrushMask, geometry: BrushGeometry, masks: BrushSource) -> CIImage {
        masks.bounds(of: correction, kind: .subjectCorrection, in: geometry)?.applied(to: mask) ?? mask
    }

    private func highlight(_ mask: CIImage, over image: CIImage) -> CIImage {
        let tinted = CIImage(color: CIColor(red: 1, green: 0.12, blue: 0.28, alpha: 0.5))
            .cropped(to: image.extent)
            .composited(over: image)
        return tinted.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image,
            kCIInputMaskImageKey: mask,
        ])
    }

    private func cached(_ image: CIImage, format: CIFormat, colorSpace name: CFString) -> CIImage? {
        guard
            let colorSpace = CGColorSpace(name: name),
            let cgImage = context.createCGImage(image, from: image.extent, format: format, colorSpace: colorSpace)
        else {
            return nil
        }
        return CIImage(cgImage: cgImage)
    }

    private func uprightProperties(of image: CIImage) -> [String: Any] {
        var properties = image.properties
        properties[kCGImagePropertyOrientation as String] = CGImagePropertyOrientation.up.rawValue
        if var tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = CGImagePropertyOrientation.up.rawValue
            properties[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        return properties
    }
}

/// Откуда брать маски мазков: для экрана из кэша, для сохранения в полном разрешении мимо него.
private enum BrushSource {
    case screen(BrushRasterizer, stroke: RenderJob.Stroke?)
    case export(BrushRasterizer)

    func bounds(of mask: BrushMask, kind: RenderJob.Stroke?, in geometry: BrushGeometry) -> BrushBounds? {
        switch self {
        case .screen(let brushes, let stroke):
            brushes.bounds(of: mask, in: geometry, isDrawing: kind != nil && kind == stroke)
        case .export(let brushes):
            brushes.exportBounds(of: mask, in: geometry)
        }
    }
}
