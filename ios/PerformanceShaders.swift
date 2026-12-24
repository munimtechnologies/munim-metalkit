import Foundation
import Metal
import MetalPerformanceShaders
import MetalPerformanceShadersGraph

// MARK: - Records

/// An `"imageFilter"` pass: one Metal Performance Shaders image kernel.
struct ImageFilterRecord: Decodable {
  var filter: String
  var sourceTextureId: String
  var destinationTextureId: String
  /// Gaussian blur, Canny.
  var sigma: Float?
  /// Box, tent, median, area and morphology kernels: odd sizes.
  var kernelWidth: Int?
  var kernelHeight: Int?
  /// Convolution weights, or dilate/erode probe values, row by row.
  var weights: [Float]?
  var bias: Float?
  /// Threshold filters.
  var threshold: Float?
  var maximumValue: Float?
  /// Canny.
  var lowThreshold: Float?
  var highThreshold: Float?
  var edgeMode: String?
}

struct HistogramOptionsRecord: Decodable {
  var entries: Int?
  var minValue: Float?
  var maxValue: Float?
}

struct MatrixMultiplyRecord: Decodable {
  var leftBufferId: String
  var rightBufferId: String
  var resultBufferId: String
  var rows: Int
  var columns: Int
  var innerDimension: Int
  var transposeLeft: Bool?
  var transposeRight: Bool?
  var alpha: Double?
  var beta: Double?
}

struct LinearSystemRecord: Decodable {
  var matrixBufferId: String
  var rightHandSideBufferId: String
  var solutionBufferId: String
  var order: Int
  var rightHandSideCount: Int?
}

struct FourierRecord: Decodable {
  var inputBufferId: String
  var outputBufferId: String
  /// Transform size, one to three dimensions, slowest-varying first.
  var shape: [Int]
  var batchCount: Int?
  var transform: String?
  var inverse: Bool?
  var scaling: String?
}

struct ImageStatisticsResult: Encodable {
  let min: [Float]
  let max: [Float]
  let mean: [Float]
  let variance: [Float]
}

struct HistogramResult: Encodable {
  let red: [UInt32]
  let green: [UInt32]
  let blue: [UInt32]
  let alpha: [UInt32]
}

struct TimedResult: Encodable {
  let gpuTimeMs: Nullable<Double>
  let cpuTimeMs: Double
}

// MARK: - Image filters

enum ImageFilters {
  static func requireMPS(_ device: MTLDevice) throws {
    guard MPSSupportsMTLDevice(device) else {
      throw MetalKitError.unsupported("Metal Performance Shaders are not supported by \(device.name).")
    }
  }

  static func prepare(_ record: ImageFilterRecord, device: MTLDevice) throws -> (MTLCommandBuffer) -> Void {
    try requireMPS(device)
    let store = MetalStore.shared
    let source = try store.textures.get(record.sourceTextureId)
    let target = try store.textures.get(record.destinationTextureId)
    guard source !== target else {
      throw MetalKitError.invalidArgument("The source and destination of an image filter must be different textures.")
    }
    guard source.usage.contains(.shaderRead), target.usage.contains(.shaderWrite) else {
      throw MetalKitError.invalidArgument(
        "An image filter reads a 'ShaderRead' texture and writes a 'ShaderWrite' texture.")
    }
    for texture in [source, target] {
      guard texture.sampleCount == 1, !MetalParsing.isDepthOrStencil(texture.pixelFormat),
        PixelFormats.info(texture.pixelFormat)?.isCompressed == false || texture === source
      else {
        throw MetalKitError.unsupported("Image filters need single-sampled, uncompressed color textures.")
      }
    }
    let kernel = try make(record, device: device)
    if !(kernel is MPSImageScale), (source.width, source.height) != (target.width, target.height) {
      throw MetalKitError.invalidArgument("'\(record.filter)' needs textures of the same size.")
    }
    switch record.edgeMode {
    case nil: break
    case "Zero": kernel.edgeMode = .zero
    case "Clamp": kernel.edgeMode = .clamp
    case let other?: throw MetalKitError.invalidArgument("Unknown edgeMode '\(other)'.")
    }
    return { kernel.encode(commandBuffer: $0, sourceTexture: source, destinationTexture: target) }
  }

  private static func make(_ record: ImageFilterRecord, device: MTLDevice) throws -> MPSUnaryImageKernel {
    func kernelSize(_ fallback: Int) throws -> (Int, Int) {
      let width = record.kernelWidth ?? fallback
      let height = record.kernelHeight ?? width
      guard width >= 1, height >= 1, width % 2 == 1, height % 2 == 1, width <= 255, height <= 255 else {
        throw MetalKitError.invalidArgument("kernelWidth and kernelHeight must be odd numbers between 1 and 255.")
      }
      return (width, height)
    }
    func weights(_ size: (Int, Int)) throws -> [Float] {
      guard let weights = record.weights, weights.count == size.0 * size.1 else {
        throw MetalKitError.invalidArgument("'\(record.filter)' needs \(size.0 * size.1) weights.")
      }
      return weights
    }
    let threshold = record.threshold ?? 0.5
    let maximum = record.maximumValue ?? 1
    switch record.filter {
    case "GaussianBlur":
      let sigma = record.sigma ?? 2
      guard sigma > 0, sigma.isFinite else { throw MetalKitError.invalidArgument("sigma must be greater than 0.") }
      return MPSImageGaussianBlur(device: device, sigma: sigma)
    case "Box":
      let size = try kernelSize(3)
      return MPSImageBox(device: device, kernelWidth: size.0, kernelHeight: size.1)
    case "Tent":
      let size = try kernelSize(3)
      return MPSImageTent(device: device, kernelWidth: size.0, kernelHeight: size.1)
    case "Median":
      let size = try kernelSize(3)
      guard size.0 == size.1, size.0 >= MPSImageMedian.minKernelDiameter(), size.0 <= MPSImageMedian.maxKernelDiameter()
      else {
        throw MetalKitError.invalidArgument(
          "A median kernel is square, between \(MPSImageMedian.minKernelDiameter()) and \(MPSImageMedian.maxKernelDiameter()).")
      }
      return MPSImageMedian(device: device, kernelDiameter: size.0)
    case "Sobel": return MPSImageSobel(device: device)
    case "Laplacian": return MPSImageLaplacian(device: device)
    case "Canny":
      var transform: [Float] = [0.299, 0.587, 0.114]
      let kernel = MPSImageCanny(device: device, linearToGrayScaleTransform: &transform, sigma: record.sigma ?? 1.41)
      if let low = record.lowThreshold { kernel.lowThreshold = low }
      if let high = record.highThreshold { kernel.highThreshold = high }
      return kernel
    case "Convolution":
      let size = try kernelSize(3)
      let values = try weights(size)
      let kernel = MPSImageConvolution(device: device, kernelWidth: size.0, kernelHeight: size.1, weights: values)
      kernel.bias = record.bias ?? 0
      return kernel
    case "Dilate", "Erode":
      let size = try kernelSize(3)
      let values = record.weights == nil ? Array(repeating: 0, count: size.0 * size.1) : try weights(size)
      return record.filter == "Dilate"
        ? MPSImageDilate(device: device, kernelWidth: size.0, kernelHeight: size.1, values: values)
        : MPSImageErode(device: device, kernelWidth: size.0, kernelHeight: size.1, values: values)
    case "AreaMax":
      let size = try kernelSize(3)
      return MPSImageAreaMax(device: device, kernelWidth: size.0, kernelHeight: size.1)
    case "AreaMin":
      let size = try kernelSize(3)
      return MPSImageAreaMin(device: device, kernelWidth: size.0, kernelHeight: size.1)
    case "ThresholdBinary":
      return MPSImageThresholdBinary(
        device: device, thresholdValue: threshold, maximumValue: maximum, linearGrayColorTransform: nil)
    case "ThresholdBinaryInverse":
      return MPSImageThresholdBinaryInverse(
        device: device, thresholdValue: threshold, maximumValue: maximum, linearGrayColorTransform: nil)
    case "ThresholdTruncate":
      return MPSImageThresholdTruncate(device: device, thresholdValue: threshold, linearGrayColorTransform: nil)
    case "ThresholdToZero":
      return MPSImageThresholdToZero(device: device, thresholdValue: threshold, linearGrayColorTransform: nil)
    case "ThresholdToZeroInverse":
      return MPSImageThresholdToZeroInverse(device: device, thresholdValue: threshold, linearGrayColorTransform: nil)
    case "LanczosScale": return MPSImageLanczosScale(device: device)
    case "BilinearScale": return MPSImageBilinearScale(device: device)
    case "Integral": return MPSImageIntegral(device: device)
    default: throw MetalKitError.invalidArgument("Unknown image filter '\(record.filter)'.")
    }
  }

  static func statistics(_ texture: MTLTexture, reply: @escaping InvokeReply) throws {
    let (device, commandBuffer) = try ExtendedAPI.makeCommandBuffer()
    try requireMPS(device)
    guard texture.usage.contains(.shaderRead), texture.sampleCount == 1 else {
      throw MetalKitError.invalidArgument("getImageStatistics needs a single-sampled 'ShaderRead' texture.")
    }
    func output() throws -> MTLTexture {
      let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: 2, height: 1, mipmapped: false)
      descriptor.usage = [.shaderRead, .shaderWrite]
      descriptor.storageMode = .shared
      guard let result = device.makeTexture(descriptor: descriptor) else {
        throw MetalKitError.gpu("Failed to allocate the statistics texture.")
      }
      return result
    }
    let (extremes, moments) = (try output(), try output())
    MPSImageStatisticsMinAndMax(device: device)
      .encode(commandBuffer: commandBuffer, sourceTexture: texture, destinationTexture: extremes)
    MPSImageStatisticsMeanAndVariance(device: device)
      .encode(commandBuffer: commandBuffer, sourceTexture: texture, destinationTexture: moments)
    func pixel(_ texture: MTLTexture, _ x: Int) -> [Float] {
      var values = [Float](repeating: 0, count: 4)
      texture.getBytes(&values, bytesPerRow: 32, from: MTLRegionMake2D(x, 0, 1, 1), mipmapLevel: 0)
      return values
    }
    ExtendedAPI.commit(commandBuffer, what: "Image statistics", reply: reply) { _, _ in
      ImageStatisticsResult(
        min: pixel(extremes, 0), max: pixel(extremes, 1), mean: pixel(moments, 0), variance: pixel(moments, 1))
    }
  }

  static func histogram(_ texture: MTLTexture, _ options: HistogramOptionsRecord?, reply: @escaping InvokeReply) throws {
    let (device, commandBuffer) = try ExtendedAPI.makeCommandBuffer()
    try requireMPS(device)
    guard texture.usage.contains(.shaderRead), texture.sampleCount == 1 else {
      throw MetalKitError.invalidArgument("getImageHistogram needs a single-sampled 'ShaderRead' texture.")
    }
    let entries = options?.entries ?? 256
    guard entries >= 256, entries <= 65536, entries.nonzeroBitCount == 1 else {
      throw MetalKitError.invalidArgument("entries must be a power of two between 256 and 65536.")
    }
    let (low, high) = (options?.minValue ?? 0, options?.maxValue ?? 1)
    var info = MPSImageHistogramInfo(
      numberOfHistogramEntries: entries, histogramForAlpha: true,
      minPixelValue: vector_float4(repeating: low), maxPixelValue: vector_float4(repeating: high))
    let kernel = MPSImageHistogram(device: device, histogramInfo: &info)
    let size = kernel.histogramSize(forSourceFormat: texture.pixelFormat)
    guard let buffer = device.makeBuffer(length: size, options: .storageModeShared) else {
      throw MetalKitError.gpu("Failed to allocate the histogram buffer.")
    }
    kernel.encode(to: commandBuffer, sourceTexture: texture, histogram: buffer, histogramOffset: 0)
    ExtendedAPI.commit(commandBuffer, what: "Image histogram", reply: reply) { _, _ in
      let values = UnsafeBufferPointer(
        start: buffer.contents().assumingMemoryBound(to: UInt32.self), count: size / 4)
      func channel(_ index: Int) -> [UInt32] {
        let start = index * entries
        return start + entries <= values.count ? Array(values[start..<start + entries]) : []
      }
      return HistogramResult(red: channel(0), green: channel(1), blue: channel(2), alpha: channel(3))
    }
  }
}

// MARK: - Matrices and Fourier transforms

enum MatrixMath {
  /// A row-major, tightly packed Float32 matrix over a buffer.
  private static func matrix(_ id: String, rows: Int, columns: Int, _ what: String) throws -> MPSMatrix {
    let buffer = try MetalStore.shared.buffers.get(id)
    guard rows > 0, columns > 0 else { throw MetalKitError.invalidArgument("Matrix dimensions must be greater than 0.") }
    try checkRange(0, rows * columns * 4, in: buffer.length, what)
    let descriptor = MPSMatrixDescriptor(rows: rows, columns: columns, rowBytes: columns * 4, dataType: .float32)
    return MPSMatrix(buffer: buffer, descriptor: descriptor)
  }

  static func multiply(_ record: MatrixMultiplyRecord, reply: @escaping InvokeReply) throws {
    let (device, commandBuffer) = try ExtendedAPI.makeCommandBuffer()
    try ImageFilters.requireMPS(device)
    let (transposeLeft, transposeRight) = (record.transposeLeft ?? false, record.transposeRight ?? false)
    let left = try matrix(
      record.leftBufferId, rows: transposeLeft ? record.innerDimension : record.rows,
      columns: transposeLeft ? record.rows : record.innerDimension, "leftBufferId")
    let right = try matrix(
      record.rightBufferId, rows: transposeRight ? record.columns : record.innerDimension,
      columns: transposeRight ? record.innerDimension : record.columns, "rightBufferId")
    let result = try matrix(record.resultBufferId, rows: record.rows, columns: record.columns, "resultBufferId")
    MPSMatrixMultiplication(
      device: device, transposeLeft: transposeLeft, transposeRight: transposeRight, resultRows: record.rows,
      resultColumns: record.columns, interiorColumns: record.innerDimension, alpha: record.alpha ?? 1,
      beta: record.beta ?? 0
    ).encode(commandBuffer: commandBuffer, leftMatrix: left, rightMatrix: right, resultMatrix: result)
    ExtendedAPI.commit(commandBuffer, what: "Matrix multiplication", reply: reply) { TimedResult(gpuTimeMs: Nullable($0), cpuTimeMs: $1) }
  }

  static func solve(_ record: LinearSystemRecord, reply: @escaping InvokeReply) throws {
    let (device, commandBuffer) = try ExtendedAPI.makeCommandBuffer()
    try ImageFilters.requireMPS(device)
    let (order, count) = (record.order, record.rightHandSideCount ?? 1)
    let source = try matrix(record.matrixBufferId, rows: order, columns: order, "matrixBufferId")
    let rhs = try matrix(record.rightHandSideBufferId, rows: order, columns: count, "rightHandSideBufferId")
    let solution = try matrix(record.solutionBufferId, rows: order, columns: count, "solutionBufferId")
    // Factor into scratch memory so the caller's matrix is left alone.
    let factorBuffer = device.makeBuffer(length: order * order * 4, options: .storageModePrivate)
    let pivotBuffer = device.makeBuffer(length: order * 4, options: .storageModePrivate)
    let statusBuffer = device.makeBuffer(length: 4, options: .storageModeShared)
    guard let factorBuffer, let pivotBuffer, let statusBuffer else {
      throw MetalKitError.gpu("Failed to allocate memory for the decomposition.")
    }
    let factors = MPSMatrix(
      buffer: factorBuffer,
      descriptor: MPSMatrixDescriptor(rows: order, columns: order, rowBytes: order * 4, dataType: .float32))
    let pivots = MPSMatrix(
      buffer: pivotBuffer, descriptor: MPSMatrixDescriptor(rows: 1, columns: order, rowBytes: order * 4, dataType: .uInt32))
    MPSMatrixDecompositionLU(device: device, rows: order, columns: order).encode(
      commandBuffer: commandBuffer, sourceMatrix: source, resultMatrix: factors, pivotIndices: pivots, info: statusBuffer)
    MPSMatrixSolveLU(device: device, transpose: false, order: order, numberOfRightHandSides: count).encode(
      commandBuffer: commandBuffer, sourceMatrix: factors, rightHandSideMatrix: rhs, pivotIndices: pivots,
      solutionMatrix: solution)
    ExtendedAPI.commit(commandBuffer, what: "Linear solve", reply: reply) { gpuTime, cpuTime in
      let status = statusBuffer.contents().load(as: Int32.self)
      guard status == MPSMatrixDecompositionStatus.success.rawValue else {
        throw MetalKitError.invalidArgument("The matrix is singular.")
      }
      return TimedResult(gpuTimeMs: Nullable(gpuTime), cpuTimeMs: cpuTime)
    }
  }

  @available(iOS 17, tvOS 17, macOS 14, *)
  static func fourier(_ record: FourierRecord) throws -> TimedResult {
    let device = try MetalContext.shared.requireDevice()
    let queue = try MetalContext.shared.requireQueue()
    try ImageFilters.requireMPS(device)
    let store = MetalStore.shared
    guard (1...3).contains(record.shape.count), record.shape.allSatisfy({ $0 > 0 }) else {
      throw MetalKitError.invalidArgument("shape needs one to three positive sizes.")
    }
    let batch = record.batchCount ?? 1
    guard batch > 0 else { throw MetalKitError.invalidArgument("batchCount must be greater than 0.") }
    let last = record.shape.last!
    let hermitean = Array(record.shape.dropLast()) + [last / 2 + 1]
    let inputShape: [Int]
    let outputShape: [Int]
    let types: (MPSDataType, MPSDataType)
    let kind = record.transform ?? "ComplexToComplex"
    switch kind {
    case "ComplexToComplex": (inputShape, outputShape, types) = (record.shape, record.shape, (.complexFloat32, .complexFloat32))
    case "RealToHermitean": (inputShape, outputShape, types) = (record.shape, hermitean, (.float32, .complexFloat32))
    case "HermiteanToReal": (inputShape, outputShape, types) = (hermitean, record.shape, (.complexFloat32, .float32))
    default: throw MetalKitError.invalidArgument("Unknown Fourier transform '\(kind)'.")
    }
    func data(_ id: String, _ shape: [Int], _ type: MPSDataType, _ what: String) throws -> MPSGraphTensorData {
      let buffer = try store.buffers.get(id)
      try checkRange(0, batch * shape.reduce(1, *) * (type == .float32 ? 4 : 8), in: buffer.length, what)
      return MPSGraphTensorData(buffer, shape: ([batch] + shape).map { NSNumber(value: $0) }, dataType: type)
    }
    let input = try data(record.inputBufferId, inputShape, types.0, "inputBufferId")
    let output = try data(record.outputBufferId, outputShape, types.1, "outputBufferId")

    let descriptor = MPSGraphFFTDescriptor()
    descriptor.inverse = record.inverse ?? (kind == "HermiteanToReal")
    switch record.scaling {
    case nil: descriptor.scalingMode = descriptor.inverse ? .size : .none
    case "None": descriptor.scalingMode = .none
    case "Size": descriptor.scalingMode = .size
    case "Unitary": descriptor.scalingMode = .unitary
    case let other?: throw MetalKitError.invalidArgument("Unknown scaling '\(other)'.")
    }
    descriptor.roundToOddHermitean = kind == "HermiteanToReal" && last % 2 == 1
    let axes = (1...record.shape.count).map { NSNumber(value: $0) }
    let graph = MPSGraph()
    let placeholder = graph.placeholder(shape: input.shape, dataType: types.0, name: nil)
    let result: MPSGraphTensor
    switch kind {
    case "RealToHermitean": result = graph.realToHermiteanFFT(placeholder, axes: axes, descriptor: descriptor, name: nil)
    case "HermiteanToReal": result = graph.HermiteanToRealFFT(placeholder, axes: axes, descriptor: descriptor, name: nil)
    default: result = graph.fastFourierTransform(placeholder, axes: axes, descriptor: descriptor, name: nil)
    }
    let start = CFAbsoluteTimeGetCurrent()
    graph.run(with: queue, feeds: [placeholder: input], targetOperations: nil, resultsDictionary: [result: output])
    return TimedResult(gpuTimeMs: Nullable(nil), cpuTimeMs: (CFAbsoluteTimeGetCurrent() - start) * 1000)
  }
}

extension ExtendedAPI {
  static let performanceShaderHandlers: [String: Handler] = [
    "getImageStatistics": .async { args, reply in
      try ImageFilters.statistics(try MetalStore.shared.textures.get(try args.next(String.self)), reply: reply)
    },
    "getImageHistogram": .async { args, reply in
      let texture = try MetalStore.shared.textures.get(try args.next(String.self))
      try ImageFilters.histogram(texture, try args.optional(), reply: reply)
    },
    "multiplyMatrices": .async { args, reply in try MatrixMath.multiply(try args.next(), reply: reply) },
    "solveLinearSystem": .async { args, reply in try MatrixMath.solve(try args.next(), reply: reply) },
    "fourierTransform": .work { args in
      guard #available(iOS 17, tvOS 17, macOS 14, *) else {
        throw MetalKitError.unsupported("Fourier transforms need iOS 17 or newer.")
      }
      return try MatrixMath.fourier(try args.next())
    },
  ]
}
