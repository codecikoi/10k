import CoreImage
import Foundation
import Metal

enum DevelopError: Error {
    case shaderUnavailable
    case processingUnavailable
}

struct DevelopParameters {
    var tone: SIMD4<Float>
    var balance: SIMD4<Float>
    var color: SIMD4<Float>
    var hueLow: SIMD4<Float>
    var hueHigh: SIMD4<Float>
    var saturationLow: SIMD4<Float>
    var saturationHigh: SIMD4<Float>
    var luminanceLow: SIMD4<Float>
    var luminanceHigh: SIMD4<Float>
    var inputOffset = SIMD2<Int32>.zero
    var alignment = SIMD2<Int32>.zero

    init(_ adjustments: Adjustments) {
        func percent(_ value: Double) -> Float { Float(value / 100) }
        func bandPair(_ value: KeyPath<BandAdjustment, Double>) -> (SIMD4<Float>, SIMD4<Float>) {
            let values = adjustments.bands.map { percent($0[keyPath: value]) }
            return (
                SIMD4(values[0], values[1], values[2], values[3]),
                SIMD4(values[4], values[5], values[6], values[7])
            )
        }
        tone = SIMD4(
            Float(adjustments.exposure),
            percent(adjustments.contrast),
            percent(adjustments.highlights),
            percent(adjustments.shadows)
        )
        balance = SIMD4(
            percent(adjustments.whites),
            percent(adjustments.blacks),
            percent(adjustments.temperature),
            percent(adjustments.tint)
        )
        color = SIMD4(percent(adjustments.vibrance), percent(adjustments.saturation), 0, 0)
        (hueLow, hueHigh) = bandPair(\.hue)
        (saturationLow, saturationHigh) = bandPair(\.saturation)
        (luminanceLow, luminanceHigh) = bandPair(\.luminance)
    }

    init(data: Data) {
        self = data.withUnsafeBytes { $0.loadUnaligned(as: DevelopParameters.self) }
    }

    var data: Data {
        withUnsafeBytes(of: self) { Data($0) }
    }
}

struct DevelopFilter: @unchecked Sendable {
    static let parametersKey = "parameters"
    static let pipelineKey = "pipeline"

    let pipeline: MTLComputePipelineState

    init(device: MTLDevice) throws {
        let library = try device.makeLibrary(source: DevelopShader.source, options: nil)
        guard let function = library.makeFunction(name: DevelopShader.functionName) else {
            throw DevelopError.shaderUnavailable
        }
        pipeline = try device.makeComputePipelineState(function: function)
    }

    func apply(_ adjustments: Adjustments, to image: CIImage) -> CIImage {
        var tone = adjustments
        tone.curve = ToneCurve()
        let developed = tone.isNeutral ? image : apply(DevelopParameters(tone), to: image)
        return adjustments.curve.isNeutral ? developed : DevelopFilter.apply(adjustments.curve, to: developed)
    }

    /// Кривые идут после остальных настроек, как в Lightroom, и считаются в Display P3 с гаммой:
    /// в нём фото с iPhone помещается целиком, и насыщенные цвета не обрезаются до sRGB.
    static func apply(_ curve: ToneCurve, to image: CIImage) -> CIImage {
        let data = curve.table().withUnsafeBufferPointer { Data(buffer: $0) }
        return image.applyingFilter("CIColorCurves", parameters: [
            "inputCurvesData": data,
            "inputCurvesDomain": CIVector(x: 0, y: 1),
            "inputColorSpace": CGColorSpace(name: CGColorSpace.displayP3)!,
        ])
    }

    func apply(_ parameters: DevelopParameters, to image: CIImage) -> CIImage {
        let arguments: [String: Any] = [
            DevelopFilter.parametersKey: parameters.data,
            DevelopFilter.pipelineKey: pipeline,
        ]
        let processed = try? DevelopProcessor.apply(withExtent: image.extent, inputs: [image], arguments: arguments)
        return processed ?? image
    }
}

final class DevelopProcessor: CIImageProcessorKernel {
    override class var outputFormat: CIFormat { .RGBAh }

    override class func formatForInput(at input: Int32) -> CIFormat { .RGBAh }

    override class func roi(forInput input: Int32, arguments: [String: Any]?, outputRect: CGRect) -> CGRect {
        outputRect
    }

    override class func process(
        with inputs: [CIImageProcessorInput]?,
        arguments: [String: Any]?,
        output: CIImageProcessorOutput
    ) throws {
        guard
            let input = inputs?.first,
            let source = input.metalTexture,
            let destination = output.metalTexture,
            let commandBuffer = output.metalCommandBuffer,
            let pipeline = arguments?[DevelopFilter.pipelineKey] as? MTLComputePipelineState,
            let data = arguments?[DevelopFilter.parametersKey] as? Data,
            let encoder = commandBuffer.makeComputeCommandEncoder()
        else {
            throw DevelopError.processingUnavailable
        }

        var parameters = DevelopParameters(data: data)
        parameters.inputOffset = SIMD2(
            Int32(output.region.minX - input.region.minX),
            Int32(input.region.maxY - output.region.maxY)
        )

        let groupWidth = pipeline.threadExecutionWidth
        let groupHeight = max(1, pipeline.maxTotalThreadsPerThreadgroup / groupWidth)
        let groups = MTLSize(
            width: (destination.width + groupWidth - 1) / groupWidth,
            height: (destination.height + groupHeight - 1) / groupHeight,
            depth: 1
        )

        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(source, index: 0)
        encoder.setTexture(destination, index: 1)
        withUnsafeBytes(of: &parameters) { bytes in
            encoder.setBytes(bytes.baseAddress!, length: bytes.count, index: 0)
        }
        encoder.dispatchThreadgroups(groups, threadsPerThreadgroup: MTLSize(width: groupWidth, height: groupHeight, depth: 1))
        encoder.endEncoding()
    }
}
