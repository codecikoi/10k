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
    /// «Человек» — всё, что на переднем плане: люди и то, что у них в руках или рядом,
    /// например машина, на которую облокотились, или ёлка в руках.
    ///
    /// Люди — по маске отдельных людей: она точнее обводит контур, не заливает узкие просветы
    /// (фон под козырьком кепки у глаза) и мягкая на волосах. Person segmentation — запасной
    /// вариант, если та модель недоступна. Предметы — по маске переднего плана («поднять
    /// объект»), см. `combined`. Если людей нет, берётся передний план целиком.
    static func detect(in image: CIImage) throws -> SubjectMask? {
        let person = Result { try personInstanceMask(in: image) }
            .flatMapError { _ in Result { try personMask(in: image) } }
        let object = Result { try objectMask(in: image) }
        switch (person, object) {
        case (.success(let people?), .success(let foreground?)):
            return SubjectMask(kind: .person, image: combined(people: people, foreground: foreground))
        case (.success(let people?), _):
            return SubjectMask(kind: .person, image: people)
        case (_, .success(let foreground?)):
            return SubjectMask(kind: .object, image: foreground)
        case (.failure(let error), .failure):
            throw error
        default:
            return nil
        }
    }

    /// Люди плюс то, что передний план добавляет к ним широким куском.
    ///
    /// Сам передний план на людях хуже: край у него жёсткий и на пару пикселей шире, на волосах
    /// остаётся каёмка фона. Поэтому от него берутся только куски, где он заметно увереннее
    /// маски людей и которые шире нескольких пикселей (морфологическое открытие убирает узкую
    /// каёмку вокруг людей). Эти куски чуть расширяются, чтобы перекрыть мягкий край человека
    /// на стыке с предметом, и в них передний план пропускается как есть: иначе на стыке руки
    /// и ёлки остаётся полупрозрачный шов.
    static func combined(people: CIImage, foreground: CIImage) -> CIImage {
        // Обе маски в размере большей: запасная маска людей бывает меньше кадра.
        let extent = people.extent.width >= foreground.extent.width ? people.extent : foreground.extent
        let people = resized(people, to: extent)
        let foreground = resized(foreground, to: extent)
        let radius = max(2, (max(extent.width, extent.height) / 200).rounded())
        // 0, где передний план увереннее людей меньше чем на 0.15, и 1 — где на 0.4 и больше.
        let beyond = people
            .applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: foreground])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 4, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 4, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 4, w: 0),
                "inputBiasVector": CIVector(x: -0.6, y: -0.6, z: -0.6, w: 0),
            ])
            .applyingFilter("CIColorClamp")
        let gate = beyond.clampedToExtent()
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: radius])
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: radius])
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: radius + 3])
            .cropped(to: extent)
        let objects = foreground.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: gate])
        return people.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: objects])
            .cropped(to: extent)
    }

    private static func resized(_ mask: CIImage, to extent: CGRect) -> CIImage {
        let source = mask.extent
        guard source != extent else { return mask }
        return mask
            .transformed(by: CGAffineTransform(translationX: -source.minX, y: -source.minY))
            .transformed(by: CGAffineTransform(scaleX: extent.width / source.width, y: extent.height / source.height))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .cropped(to: extent)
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
        if let mask = try foregroundMask(in: image) {
            return mask
        }
        return try salientObjectMask(in: image)
    }

    private static func foregroundMask(in image: CIImage) throws -> CIImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            return nil
        }
        let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
    }

    /// Запасной поиск, когда передний план по всему кадру пуст.
    ///
    /// Модель переднего плана пропускает предмет, который занимает небольшую часть кадра или
    /// сливается с фоном: у тестера так вышло с белой машиной у тёмной стены. Объект в рамке
    /// заметности (objectness saliency) она при этом находит, если ей показать только эту рамку
    /// с запасом по краям. Найденные куски возвращаются на своё место в кадре.
    private static func salientObjectMask(in image: CIImage) throws -> CIImage? {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        try VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
        let extent = image.extent
        var found: CIImage?
        for object in (request.results?.first?.salientObjects ?? []).prefix(3) {
            let normalized = object.boundingBox
            let box = CGRect(
                x: extent.minX + normalized.minX * extent.width,
                y: extent.minY + normalized.minY * extent.height,
                width: normalized.width * extent.width,
                height: normalized.height * extent.height
            )
            let crop = box.insetBy(dx: -box.width / 4, dy: -box.height / 4).intersection(extent).integral
            // Рамка почти во весь кадр ничего не даст: весь кадр уже проверен.
            guard crop.width * crop.height < extent.width * extent.height * 0.8 else { continue }
            let part = image.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            guard let mask = try foregroundMask(in: part) else { continue }
            let placed = mask.transformed(by: CGAffineTransform(translationX: crop.minX, y: crop.minY))
            found = found.map { placed.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? placed
        }
        guard let found else { return nil }
        return found.composited(over: CIImage(color: .black).cropped(to: extent)).cropped(to: extent)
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
