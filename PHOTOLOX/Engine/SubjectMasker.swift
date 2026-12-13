import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Vision

enum SubjectKind: Sendable {
    case person
    case object
}

enum MaskEdge: CaseIterable, Hashable, Sendable {
    case toBackground
    case shared
    case toSubject

    init(for edit: Edit) {
        switch (edit.subject.isNeutral, edit.background.isNeutral) {
        case (true, false): self = .toBackground
        case (false, true): self = .toSubject
        default: self = .shared
        }
    }

    func apply(to fitted: CIImage) -> CIImage {
        let extent = fitted.extent
        let radius = max(1, (max(extent.width, extent.height) / 1400).rounded())
        var shaped = fitted.clampedToExtent()
        if let morphology {
            shaped = shaped.applyingFilter(morphology, parameters: [kCIInputRadiusKey: radius])
        }
        return leveled(shaped).cropped(to: extent)
    }

    private var morphology: String? {
        switch self {
        case .toBackground: "CIMorphologyMinimum"
        case .shared: nil
        case .toSubject: "CIMorphologyMaximum"
        }
    }

    private var levels: ClosedRange<CGFloat> {
        switch self {
        case .toBackground: 0.35...0.95
        case .shared: 0.2...0.8
        case .toSubject: 0.05...0.65
        }
    }

    private func leveled(_ mask: CIImage) -> CIImage {
        let gain = 1 / (levels.upperBound - levels.lowerBound)
        let offset = -levels.lowerBound * gain
        return mask
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: gain, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: gain, w: 0),
                "inputBiasVector": CIVector(x: offset, y: offset, z: offset, w: 0),
            ])
            .applyingFilter("CIColorClamp")
    }
}

struct SubjectMask: Sendable {
    let kind: SubjectKind
    let image: CIImage

    func fitted(to guide: CIImage) -> CIImage {
        let target = guide.extent
        let source = image.extent
        let smallWidth = min(source.width, target.width)
        let smallHeight = smallWidth * target.height / target.width
        let small = image
            .transformed(by: CGAffineTransform(translationX: -source.minX, y: -source.minY))
            .transformed(by: CGAffineTransform(scaleX: smallWidth / source.width, y: smallHeight / source.height))
            .transformed(by: CGAffineTransform(translationX: target.minX, y: target.minY))

        let upsampled: CIImage
        if smallWidth < target.width {
            let filter = CIFilter.edgePreserveUpsample()
            filter.inputImage = guide
            filter.smallImage = small
            filter.spatialSigma = 3
            filter.lumaSigma = 0.15
            upsampled = filter.outputImage ?? small
        } else {
            upsampled = small
        }
        return upsampled.cropped(to: target)
    }
}

enum SubjectMasker {
    /// Сначала маска отдельных людей: она точнее обводит контур и не заливает узкие просветы
    /// между частями тела, например фон под козырьком кепки у глаза, а край на волосах у неё
    /// такой же мягкий. Person segmentation — запасной вариант, если та модель недоступна.
    /// Если людей нет, ищется любой объект на переднем плане.
    static func detect(in image: CIImage) throws -> SubjectMask? {
        let person = Result { try personInstanceMask(in: image) }
            .flatMapError { _ in Result { try personMask(in: image) } }
        if case .success(let mask?) = person {
            return SubjectMask(kind: .person, image: mask)
        }
        let object = Result { try objectMask(in: image) }
        if case .success(let mask?) = object {
            return SubjectMask(kind: .object, image: mask)
        }
        if case .failure(let error) = person, case .failure = object {
            throw error
        }
        return nil
    }

    private static func personInstanceMask(in image: CIImage) throws -> CIImage? {
        let request = VNGeneratePersonInstanceMaskRequest()
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            return nil
        }
        let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
    }

    private static func personMask(in image: CIImage) throws -> CIImage? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
        guard let buffer = request.results?.first?.pixelBuffer, coverage(of: buffer) > 0.01 else {
            return nil
        }
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
    }

    private static func objectMask(in image: CIImage) throws -> CIImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            return nil
        }
        let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
    }

    private static func coverage(of buffer: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return 0 }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var covered = 0
        for row in stride(from: 0, to: height, by: 4) {
            for column in stride(from: 0, to: width, by: 4) where pixels[row * rowBytes + column] > 127 {
                covered += 1
            }
        }
        let sampled = ((height + 3) / 4) * ((width + 3) / 4)
        return sampled == 0 ? 0 : Double(covered) / Double(sampled)
    }
}
