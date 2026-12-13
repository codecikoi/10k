import CoreImage
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

struct LoadedPhoto: Sendable {
    let data: Data
    let preview: CIImage
}

struct DetectedSubject: Sendable {
    let mask: SubjectMask
    let previews: [MaskEdge: CIImage]
}

struct RenderJob: Sendable {
    let source: CIImage
    let subject: DetectedSubject?
    let edit: Edit
    let highlightedRegion: Region?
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

    private let context: CIContext
    private let develop: DevelopFilter

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw RendererError.metalUnavailable }
        develop = try DevelopFilter(device: device)
        context = CIContext(mtlDevice: device, options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .workingFormat: CIFormat.RGBAh,
            .name: "PHOTOLOX",
        ])
    }

    func loadPhoto(from data: Data) -> LoadedPhoto? {
        guard let original = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let extent = original.extent
        let scale = min(1, PhotoRenderer.previewDimension / max(extent.width, extent.height))
        let scaled = original
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
        let size = CGRect(x: 0, y: 0, width: floor(extent.width * scale), height: floor(extent.height * scale))
        guard let preview = cached(scaled.cropped(to: size), format: .RGBAh, colorSpace: CGColorSpace.extendedLinearSRGB) else {
            return nil
        }
        return LoadedPhoto(data: data, preview: preview)
    }

    func detectSubject(in preview: CIImage) throws -> DetectedSubject? {
        guard
            let mask = try SubjectMasker.detect(in: preview),
            let fitted = cached(mask.fitted(to: preview), format: .Lh, colorSpace: CGColorSpace.linearGray)
        else {
            return nil
        }
        let previews = MaskEdge.allCases.reduce(into: [MaskEdge: CIImage]()) { previews, edge in
            previews[edge] = cached(edge.apply(to: fitted), format: .Lh, colorSpace: CGColorSpace.linearGray)
        }
        guard previews.count == MaskEdge.allCases.count else { return nil }
        return DetectedSubject(mask: mask, previews: previews)
    }

    func render(_ job: RenderJob) -> CGImage? {
        let mask = job.subject?.previews[MaskEdge(for: job.edit)]
        var image = compose(job.source, mask: mask, edit: job.edit)
        if let region = job.highlightedRegion, region != .photo, let mask {
            image = highlight(region, of: image, mask: mask)
        }
        return context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!)
    }

    func export(_ photo: LoadedPhoto, subject: SubjectMask?, edit: Edit) throws -> EncodedPhoto {
        guard let original = CIImage(data: photo.data, options: [.applyOrientationProperty: true]) else {
            throw RendererError.unreadablePhoto
        }
        let mask = edit.separatesSubject ? subject.map { MaskEdge(for: edit).apply(to: $0.fitted(to: original)) } : nil
        let output = compose(original, mask: mask, edit: edit).settingProperties(uprightProperties(of: original))
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)!
        let quality = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95]

        // JPEG, а не HEIC: так попросил пользователь. JPEG открывается везде, в том числе на Windows.
        // Display P3 и EXIF сохраняются, как у камеры iPhone в режиме «Наиболее совместимый».
        guard let jpeg = context.jpegRepresentation(of: output, colorSpace: colorSpace, options: quality) else {
            throw RendererError.encodingFailed
        }
        return EncodedPhoto(data: jpeg, type: .jpeg)
    }

    private func compose(_ source: CIImage, mask: CIImage?, edit: Edit) -> CIImage {
        let base = develop.apply(edit.photo, to: source)
        guard let mask, edit.separatesSubject else { return base }
        let subject = develop.apply(edit.subject, to: base)
        let background = develop.apply(edit.background, to: base)
        return subject.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: background,
            kCIInputMaskImageKey: mask,
        ])
    }

    private func highlight(_ region: Region, of image: CIImage, mask: CIImage) -> CIImage {
        let regionMask = region == .background ? mask.applyingFilter("CIColorInvert") : mask
        let tinted = CIImage(color: CIColor(red: 1, green: 0.12, blue: 0.28, alpha: 0.5))
            .cropped(to: image.extent)
            .composited(over: image)
        return tinted.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image,
            kCIInputMaskImageKey: regionMask,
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
