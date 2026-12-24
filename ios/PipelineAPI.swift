import Foundation
import Metal

// MARK: - Records

struct LibraryOptionsRecord: Decodable {
  var languageVersion: String?
  var mathMode: String?
  var preprocessorMacros: [String: MacroValue]?
  var optimizationLevel: String?
  var preserveInvariance: Bool?
  var enableLogging: Bool?
  /// `"metal4"` compiles with an `MTL4Compiler`.
  var compiler: String?
}

enum MacroValue: Decodable {
  case number(Double)
  case text(String)
  case flag(Bool)

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let flag = try? container.decode(Bool.self) {
      self = .flag(flag)
    } else if let number = try? container.decode(Double.self) {
      self = .number(number)
    } else {
      self = .text(try container.decode(String.self))
    }
  }

  var object: NSObject {
    switch self {
    case .number(let value): return value == value.rounded() ? NSNumber(value: Int(value)) : NSNumber(value: value)
    case .text(let value): return value as NSString
    case .flag(let value): return NSNumber(value: value ? 1 : 0)
    }
  }
}

/// `true`, `3`, `[1, 0.5]`: the type comes from the shader's own declaration.
struct ConstantValue: Decodable {
  let values: [Double]

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let flag = try? container.decode(Bool.self) {
      values = [flag ? 1 : 0]
    } else if let number = try? container.decode(Double.self) {
      values = [number]
    } else if let flags = try? container.decode([Bool].self) {
      values = flags.map { $0 ? 1 : 0 }
    } else {
      values = try container.decode([Double].self)
    }
  }
}

struct ComputePipelineOptionsRecord: Decodable {
  var constants: [String: ConstantValue]?
  var label: String?
  var binaryArchiveId: String?
  var supportIndirectCommandBuffers: Bool?
  var threadGroupSizeIsMultipleOfThreadExecutionWidth: Bool?
  var maxTotalThreadsPerThreadgroup: Int?
  var compiler: String?
}

struct VertexAttributeRecord: Decodable {
  var format: String
  var offset: Int?
  var bufferIndex: Int?
}

struct VertexLayoutRecord: Decodable {
  var stride: Int
  var stepFunction: String?
  var stepRate: Int?
}

struct VertexDescriptorRecord: Decodable {
  var layouts: [VertexLayoutRecord]
  var attributes: [VertexAttributeRecord]
}

struct ColorAttachmentPipelineRecord: Decodable {
  var pixelFormat: String?
  var isBlendingEnabled: Bool?
  var rgbBlendOperation: String?
  var alphaBlendOperation: String?
  var sourceRGBBlendFactor: String?
  var sourceAlphaBlendFactor: String?
  var destinationRGBBlendFactor: String?
  var destinationAlphaBlendFactor: String?
  var writeMask: WriteMaskRecord?
}

/// One channel name or a list of them.
struct WriteMaskRecord: Decodable {
  let mask: MTLColorWriteMask

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    let names = try (try? container.decode(String.self)).map { [$0] } ?? container.decode([String].self)
    var mask: MTLColorWriteMask = []
    for name in names {
      switch name {
      case "All": mask = .all
      case "None": break
      case "Red": mask.insert(.red)
      case "Green": mask.insert(.green)
      case "Blue": mask.insert(.blue)
      case "Alpha": mask.insert(.alpha)
      default: throw DecodingError.dataCorruptedError(in: container, debugDescription: "unknown color channel '\(name)'")
      }
    }
    self.mask = mask
  }
}

struct RenderPipelineRecord: Decodable {
  var libraryId: String?
  var vertexFunction: String?
  var fragmentFunction: String?
  var objectFunction: String?
  var meshFunction: String?
  var colorAttachments: [ColorAttachmentPipelineRecord]?
  var depthAttachmentPixelFormat: String?
  var stencilAttachmentPixelFormat: String?
  var sampleCount: Int?
  var alphaToCoverageEnabled: Bool?
  var alphaToOneEnabled: Bool?
  var rasterizationEnabled: Bool?
  var vertexDescriptor: VertexDescriptorRecord?
  var inputPrimitiveTopology: String?
  var constants: [String: ConstantValue]?
  var label: String?
  var binaryArchiveId: String?
  var supportIndirectCommandBuffers: Bool?
  var maxVertexAmplificationCount: Int?
  var payloadMemoryLength: Int?
}

// MARK: - Results

struct ComputePipelineResult: Encodable {
  let id: String
  let functionName: String
  let threadExecutionWidth: Int
  let maxTotalThreadsPerThreadgroup: Int
}

struct RenderPipelineResult: Encodable {
  struct Attachment: Encodable {
    let pixelFormat: String
    let isBlendingEnabled: Bool
  }
  let id: String
  let vertexFunction: String
  let fragmentFunction: String
  let colorAttachments: [Attachment]
  let sampleCount: Int
  let rasterSampleCount: Int
  let alphaToCoverageEnabled: Bool
  let alphaToOneEnabled: Bool
  let rasterizationEnabled: Bool
}

struct FunctionConstantResult: Encodable {
  let name: String
  let index: Int
  let type: String
  let required: Bool
}

// MARK: - Factory

enum PipelineFactory {
  static func compileOptions(_ record: LibraryOptionsRecord) throws -> MTLCompileOptions {
    let options = MTLCompileOptions()
    if let name = record.languageVersion {
      let parts = name.split(separator: ".").compactMap { UInt($0) }
      let known: [String: Int] = ["2.4": 15, "3.0": 16, "3.1": 17, "3.2": 18, "4.0": 26, "4.1": 27]
      guard parts.count == 2, let major = known[name],
        let version = MTLLanguageVersion(rawValue: parts[0] << 16 + parts[1])
      else {
        throw MetalKitError.invalidArgument("Unknown languageVersion '\(name)'.")
      }
      guard ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: major, minorVersion: 0, patchVersion: 0))
      else {
        throw MetalKitError.unsupported("Metal Shading Language \(name) needs iOS \(major) or newer.")
      }
      options.languageVersion = version
    }
    if let macros = record.preprocessorMacros {
      options.preprocessorMacros = macros.mapValues(\.object)
    }
    if let mode = record.mathMode {
      guard let index = ["Safe", "Relaxed", "Fast"].firstIndex(of: mode) else {
        throw MetalKitError.invalidArgument("Unknown mathMode '\(mode)'.")
      }
      if #available(iOS 18, tvOS 18, macOS 15, *) {
        options.mathMode = [MTLMathMode.safe, .relaxed, .fast][index]
      } else {
        options.fastMathEnabled = mode != "Safe"
      }
    }
    switch record.optimizationLevel {
    case nil, "Default": break
    case "Size": options.optimizationLevel = .size
    case let other?: throw MetalKitError.invalidArgument("Unknown optimizationLevel '\(other)'.")
    }
    options.preserveInvariance = record.preserveInvariance ?? false
    if record.enableLogging == true {
      guard #available(iOS 18, tvOS 18, macOS 15, *) else {
        throw MetalKitError.unsupported("Shader logging needs iOS 18 or newer.")
      }
      options.enableLogging = true
    }
    return options
  }

  static func function(
    named name: String, in library: MTLLibrary, constants: [String: ConstantValue]?
  ) throws -> MTLFunction {
    guard let function = library.makeFunction(name: name) else {
      throw MetalKitError.invalidArgument(
        "Function '\(name)' not found in library. Available: \(library.functionNames.joined(separator: ", ")).")
    }
    let declared = function.functionConstantsDictionary
    if declared.isEmpty { return function }
    let missing = declared.values.filter { $0.required && constants?[$0.name] == nil }.map(\.name).sorted()
    guard missing.isEmpty else {
      throw MetalKitError.invalidArgument("Function '\(name)' needs function constants: \(missing.joined(separator: ", ")).")
    }
    let values = try constantValues(constants ?? [:], function: name, library: library)
    do {
      return try library.makeFunction(name: name, constantValues: values)
    } catch {
      throw MetalKitError.make("ERR_SHADER_COMPILATION", "Specializing '\(name)' failed: \(error.localizedDescription)")
    }
  }

  /// Constant values for a function, typed by the function's own declarations.
  static func constantValues(
    _ constants: [String: ConstantValue], function name: String, library: MTLLibrary
  ) throws -> MTLFunctionConstantValues {
    let declared = library.makeFunction(name: name)?.functionConstantsDictionary ?? [:]
    let values = MTLFunctionConstantValues()
    for (key, value) in constants {
      if let constant = declared[key] { try set(value.values, for: constant, in: values) }
    }
    return values
  }

  /// Every constant a pipeline is given must exist in at least one of its functions.
  static func checkConstants(_ constants: [String: ConstantValue]?, functions: [String], library: MTLLibrary) throws {
    guard let constants, !constants.isEmpty else { return }
    let declared = Set(functions.flatMap { name in
      library.makeFunction(name: name).map { Array($0.functionConstantsDictionary.keys) } ?? []
    })
    let unknown = constants.keys.filter { !declared.contains($0) }.sorted()
    guard unknown.isEmpty else {
      throw MetalKitError.invalidArgument(
        "Unknown function constants: \(unknown.joined(separator: ", ")). Declared: \(declared.sorted().joined(separator: ", ")).")
    }
  }

  private static func set(_ values: [Double], for constant: MTLFunctionConstant, in target: MTLFunctionConstantValues) throws {
    guard let (scalar, count) = scalarType(constant.type) else {
      throw MetalKitError.unsupported("Function constant '\(constant.name)' has an unsupported type.")
    }
    guard values.count == count else {
      throw MetalKitError.invalidArgument("Function constant '\(constant.name)' needs \(count) value(s), got \(values.count).")
    }
    func store<T>(_ converted: [T]) {
      converted.withUnsafeBytes { target.setConstantValue($0.baseAddress!, type: constant.type, index: constant.index) }
    }
    func integers<T: FixedWidthInteger>(_ type: T.Type) throws -> [T] {
      try values.map { value in
        guard let converted = T(exactly: value) else {
          throw MetalKitError.invalidArgument("Function constant '\(constant.name)' cannot hold \(value).")
        }
        return converted
      }
    }
    switch scalar {
    case .bool: store(values.map { $0 != 0 })
    case .float: store(values.map { Float($0) })
    case .half: store(values.map { Float16($0) })
    case .int: store(try integers(Int32.self))
    case .uint: store(try integers(UInt32.self))
    case .short: store(try integers(Int16.self))
    case .ushort: store(try integers(UInt16.self))
    case .char: store(try integers(Int8.self))
    case .uchar: store(try integers(UInt8.self))
    default: throw MetalKitError.unsupported("Function constant '\(constant.name)' has an unsupported type.")
    }
  }

  /// Scalar type and component count. The vector types of a family have consecutive raw values.
  private static func scalarType(_ type: MTLDataType) -> (MTLDataType, Int)? {
    for scalar in [MTLDataType.float, .half, .int, .uint, .short, .ushort, .char, .uchar, .bool] {
      let step = Int(type.rawValue) - Int(scalar.rawValue)
      if (0..<4).contains(step) { return (scalar, step + 1) }
    }
    return nil
  }

  static func typeName(_ type: MTLDataType) -> String {
    guard let (scalar, count) = scalarType(type) else { return "unknown" }
    let names: [MTLDataType: String] = [
      .float: "float", .half: "half", .int: "int", .uint: "uint", .short: "short", .ushort: "ushort",
      .char: "char", .uchar: "uchar", .bool: "bool",
    ]
    return (names[scalar] ?? "unknown") + (count > 1 ? "\(count)" : "")
  }

  private static func checkStage(_ function: MTLFunction, _ type: MTLFunctionType, _ what: String) throws -> MTLFunction {
    guard function.functionType == type else {
      throw MetalKitError.invalidArgument("'\(function.name)' is not a \(what) function.")
    }
    return function
  }

  static func makeCompute(
    libraryId: String, functionName: String, options: ComputePipelineOptionsRecord?, owner: ObjectIdentifier
  ) throws -> ComputePipelineResult {
    let store = MetalStore.shared
    let device = try MetalContext.shared.requireDevice()
    let library = try store.libraries.get(libraryId)
    try checkConstants(options?.constants, functions: [functionName], library: library)
    let pipeline: MTLComputePipelineState
    if try Metal4.isRequested(options?.compiler) {
      pipeline = try Metal4.makeComputePipeline(library: library, functionName: functionName, options: options)
    } else {
      let function = try checkStage(
        try function(named: functionName, in: library, constants: options?.constants), .kernel, "kernel")
      let descriptor = MTLComputePipelineDescriptor()
      descriptor.computeFunction = function
      if let label = options?.label { descriptor.label = label }
      descriptor.supportIndirectCommandBuffers = options?.supportIndirectCommandBuffers ?? false
      descriptor.threadGroupSizeIsMultipleOfThreadExecutionWidth =
        options?.threadGroupSizeIsMultipleOfThreadExecutionWidth ?? false
      if let limit = options?.maxTotalThreadsPerThreadgroup {
        guard limit > 0 else { throw MetalKitError.invalidArgument("maxTotalThreadsPerThreadgroup must be positive.") }
        descriptor.maxTotalThreadsPerThreadgroup = limit
      }
      let archive = try options?.binaryArchiveId.map { try store.archives.get($0) }
      if let archive { descriptor.binaryArchives = [archive] }
      do {
        pipeline = try device.makeComputePipelineState(descriptor: descriptor, options: [], reflection: nil)
        try archive?.addComputePipelineFunctions(descriptor: descriptor)
      } catch {
        throw MetalKitError.gpu("Failed to create compute pipeline: \(error.localizedDescription)")
      }
    }
    return ComputePipelineResult(
      id: store.computePipelines.insert(pipeline, owner: owner),
      functionName: functionName,
      threadExecutionWidth: pipeline.threadExecutionWidth,
      maxTotalThreadsPerThreadgroup: pipeline.maxTotalThreadsPerThreadgroup)
  }

  static func makeRender(_ record: RenderPipelineRecord, owner: ObjectIdentifier) throws -> RenderPipelineResult {
    let store = MetalStore.shared
    let device = try MetalContext.shared.requireDevice()
    let isMesh = record.meshFunction != nil
    guard let libraryId = record.libraryId, !libraryId.isEmpty,
      isMesh || record.vertexFunction?.isEmpty == false
    else {
      throw MetalKitError.invalidArgument(
        "createRenderPipelineState requires libraryId and vertexFunction (or meshFunction).")
    }
    let library = try store.libraries.get(libraryId)
    let names = [record.vertexFunction, record.fragmentFunction, record.objectFunction, record.meshFunction]
    try checkConstants(record.constants, functions: names.compactMap { $0 }, library: library)
    func load(_ name: String?, _ type: MTLFunctionType, _ what: String) throws -> MTLFunction? {
      guard let name else { return nil }
      return try checkStage(try function(named: name, in: library, constants: record.constants), type, what)
    }

    let attachments = record.colorAttachments ?? [ColorAttachmentPipelineRecord()]
    guard attachments.count <= 8 else {
      throw MetalKitError.invalidArgument("At most 8 color attachments are supported.")
    }
    let formats = try attachments.map { try MetalParsing.pixelFormat($0.pixelFormat ?? "BGRA8Unorm") }
    let depth = try record.depthAttachmentPixelFormat.map { try MetalParsing.pixelFormat($0) } ?? .invalid
    let stencil = try record.stencilAttachmentPixelFormat.map { try MetalParsing.pixelFormat($0) } ?? .invalid
    let sampleCount = record.sampleCount ?? 1
    guard sampleCount >= 1, device.supportsTextureSampleCount(sampleCount) else {
      throw MetalKitError.unsupported("sampleCount \(sampleCount) is not supported by \(device.name).")
    }
    func configure(_ targets: MTLRenderPipelineColorAttachmentDescriptorArray) throws {
      for (index, attachment) in attachments.enumerated() {
        guard let target = targets[index] else { continue }
        target.pixelFormat = formats[index]
        target.writeMask = attachment.writeMask?.mask ?? .all
        guard attachment.isBlendingEnabled == true else { continue }
        target.isBlendingEnabled = true
        target.rgbBlendOperation = try MetalParsing.blendOperation(attachment.rgbBlendOperation)
        target.alphaBlendOperation = try MetalParsing.blendOperation(attachment.alphaBlendOperation)
        target.sourceRGBBlendFactor = try MetalParsing.blendFactor(attachment.sourceRGBBlendFactor, default: .sourceAlpha)
        target.sourceAlphaBlendFactor = try MetalParsing.blendFactor(attachment.sourceAlphaBlendFactor, default: .one)
        target.destinationRGBBlendFactor = try MetalParsing.blendFactor(
          attachment.destinationRGBBlendFactor, default: .oneMinusSourceAlpha)
        target.destinationAlphaBlendFactor = try MetalParsing.blendFactor(
          attachment.destinationAlphaBlendFactor, default: .oneMinusSourceAlpha)
      }
    }
    let archive = try record.binaryArchiveId.map { try store.archives.get($0) }
    let indirect = record.supportIndirectCommandBuffers ?? false

    let state: MTLRenderPipelineState
    if isMesh {
      guard let family = GPUFamilies.appleFamily(7), device.supportsFamily(family) else {
        throw MetalKitError.unsupported("Mesh shaders need an Apple A14 / M1 GPU or newer.")
      }
      let descriptor = MTLMeshRenderPipelineDescriptor()
      if let label = record.label { descriptor.label = label }
      descriptor.objectFunction = try load(record.objectFunction, .object, "object")
      descriptor.meshFunction = try load(record.meshFunction, .mesh, "mesh")
      descriptor.fragmentFunction = try load(record.fragmentFunction, .fragment, "fragment")
      if let length = record.payloadMemoryLength { descriptor.payloadMemoryLength = length }
      try configure(descriptor.colorAttachments)
      descriptor.depthAttachmentPixelFormat = depth
      descriptor.stencilAttachmentPixelFormat = stencil
      descriptor.rasterSampleCount = sampleCount
      descriptor.isAlphaToCoverageEnabled = record.alphaToCoverageEnabled ?? false
      descriptor.isAlphaToOneEnabled = record.alphaToOneEnabled ?? false
      descriptor.isRasterizationEnabled = record.rasterizationEnabled ?? true
      if indirect {
        guard #available(iOS 17, tvOS 18.1, macOS 14, *) else {
          throw MetalKitError.unsupported("Mesh pipelines in indirect command buffers need iOS 17 or newer.")
        }
        descriptor.supportIndirectCommandBuffers = true
      }
      do {
        state = try device.makeRenderPipelineState(descriptor: descriptor, options: []).0
      } catch {
        throw MetalKitError.gpu("Failed to create mesh render pipeline: \(error.localizedDescription)")
      }
    } else {
      let descriptor = MTLRenderPipelineDescriptor()
      if let label = record.label { descriptor.label = label }
      descriptor.vertexFunction = try load(record.vertexFunction, .vertex, "vertex")
      descriptor.fragmentFunction = try load(record.fragmentFunction, .fragment, "fragment")
      descriptor.vertexDescriptor = try record.vertexDescriptor.map { try vertexDescriptor($0) }
      if descriptor.vertexDescriptor == nil,
        descriptor.vertexFunction?.vertexAttributes?.contains(where: \.isActive) == true
      {
        throw MetalKitError.invalidArgument(
          "'\(record.vertexFunction ?? "")' reads [[stage_in]] attributes, so it needs a vertexDescriptor.")
      }
      switch record.inputPrimitiveTopology {
      case nil, "Unspecified": descriptor.inputPrimitiveTopology = .unspecified
      case "Point": descriptor.inputPrimitiveTopology = .point
      case "Line": descriptor.inputPrimitiveTopology = .line
      case "Triangle": descriptor.inputPrimitiveTopology = .triangle
      case let other?: throw MetalKitError.invalidArgument("Unknown inputPrimitiveTopology '\(other)'.")
      }
      try configure(descriptor.colorAttachments)
      descriptor.depthAttachmentPixelFormat = depth
      descriptor.stencilAttachmentPixelFormat = stencil
      descriptor.rasterSampleCount = sampleCount
      descriptor.isAlphaToCoverageEnabled = record.alphaToCoverageEnabled ?? false
      descriptor.isAlphaToOneEnabled = record.alphaToOneEnabled ?? false
      descriptor.isRasterizationEnabled = record.rasterizationEnabled ?? true
      descriptor.supportIndirectCommandBuffers = indirect
      if let count = record.maxVertexAmplificationCount {
        guard count >= 1, device.supportsVertexAmplificationCount(count) else {
          throw MetalKitError.unsupported("maxVertexAmplificationCount \(count) is not supported by \(device.name).")
        }
        descriptor.maxVertexAmplificationCount = count
      }
      if let archive { descriptor.binaryArchives = [archive] }
      do {
        state = try device.makeRenderPipelineState(descriptor: descriptor)
        try archive?.addRenderPipelineFunctions(descriptor: descriptor)
      } catch {
        throw MetalKitError.gpu("Failed to create render pipeline: \(error.localizedDescription)")
      }
    }
    let entry = RenderPipelineEntry(
      state: state, colorPixelFormats: formats, depthPixelFormat: depth, stencilPixelFormat: stencil,
      sampleCount: sampleCount, isMesh: isMesh, supportsIndirectCommandBuffers: indirect)
    return RenderPipelineResult(
      id: store.renderPipelines.insert(entry, owner: owner),
      vertexFunction: record.vertexFunction ?? record.meshFunction ?? "",
      fragmentFunction: record.fragmentFunction ?? "",
      colorAttachments: attachments.map {
        .init(pixelFormat: $0.pixelFormat ?? "BGRA8Unorm", isBlendingEnabled: $0.isBlendingEnabled ?? false)
      },
      sampleCount: sampleCount,
      rasterSampleCount: sampleCount,
      alphaToCoverageEnabled: record.alphaToCoverageEnabled ?? false,
      alphaToOneEnabled: record.alphaToOneEnabled ?? false,
      rasterizationEnabled: record.rasterizationEnabled ?? true)
  }

  static func vertexDescriptor(_ record: VertexDescriptorRecord) throws -> MTLVertexDescriptor {
    let descriptor = MTLVertexDescriptor()
    guard record.attributes.count <= 31, record.layouts.count <= 31 else {
      throw MetalKitError.invalidArgument("At most 31 vertex attributes and layouts are supported.")
    }
    for (index, attribute) in record.attributes.enumerated() {
      let slot = attribute.bufferIndex ?? 0
      guard record.layouts.indices.contains(slot) else {
        throw MetalKitError.invalidArgument("Vertex attribute \(index) uses bufferIndex \(slot), which has no layout.")
      }
      descriptor.attributes[index].format = try vertexFormat(attribute.format)
      descriptor.attributes[index].offset = attribute.offset ?? 0
      descriptor.attributes[index].bufferIndex = slot
    }
    for (index, layout) in record.layouts.enumerated() {
      guard layout.stride > 0, layout.stride % 4 == 0 else {
        throw MetalKitError.invalidArgument("Vertex layout \(index) needs a stride that is a positive multiple of 4.")
      }
      descriptor.layouts[index].stride = layout.stride
      switch layout.stepFunction {
      case nil, "PerVertex": descriptor.layouts[index].stepFunction = .perVertex
      case "PerInstance": descriptor.layouts[index].stepFunction = .perInstance
      case "Constant": descriptor.layouts[index].stepFunction = .constant
      case let other?: throw MetalKitError.invalidArgument("Unknown vertex step function '\(other)'.")
      }
      descriptor.layouts[index].stepRate = layout.stepFunction == "Constant" ? 0 : (layout.stepRate ?? 1)
    }
    return descriptor
  }

  static func vertexFormat(_ name: String) throws -> MTLVertexFormat {
    let formats: [String: MTLVertexFormat] = [
      "UChar": .uchar, "UChar2": .uchar2, "UChar3": .uchar3, "UChar4": .uchar4,
      "Char": .char, "Char2": .char2, "Char3": .char3, "Char4": .char4,
      "UCharNormalized": .ucharNormalized, "UChar2Normalized": .uchar2Normalized,
      "UChar3Normalized": .uchar3Normalized, "UChar4Normalized": .uchar4Normalized,
      "UChar4Normalized_BGRA": .uchar4Normalized_bgra,
      "CharNormalized": .charNormalized, "Char2Normalized": .char2Normalized,
      "Char3Normalized": .char3Normalized, "Char4Normalized": .char4Normalized,
      "UShort": .ushort, "UShort2": .ushort2, "UShort3": .ushort3, "UShort4": .ushort4,
      "Short": .short, "Short2": .short2, "Short3": .short3, "Short4": .short4,
      "UShortNormalized": .ushortNormalized, "UShort2Normalized": .ushort2Normalized,
      "UShort3Normalized": .ushort3Normalized, "UShort4Normalized": .ushort4Normalized,
      "ShortNormalized": .shortNormalized, "Short2Normalized": .short2Normalized,
      "Short3Normalized": .short3Normalized, "Short4Normalized": .short4Normalized,
      "Half": .half, "Half2": .half2, "Half3": .half3, "Half4": .half4,
      "Float": .float, "Float2": .float2, "Float3": .float3, "Float4": .float4,
      "Int": .int, "Int2": .int2, "Int3": .int3, "Int4": .int4,
      "UInt": .uint, "UInt2": .uint2, "UInt3": .uint3, "UInt4": .uint4,
      "Int1010102Normalized": .int1010102Normalized, "UInt1010102Normalized": .uint1010102Normalized,
    ]
    guard let format = formats[name] else {
      throw MetalKitError.invalidArgument("Unknown vertex format '\(name)'.")
    }
    return format
  }
}

// MARK: - Handlers

extension ExtendedAPI {
  private static func add(_ library: MTLLibrary, _ args: InvokeArgs) -> String {
    return MetalStore.shared.libraries.insert(library, owner: args.owner)
  }

  /// A file inside the caches directory whose name cannot leave it.
  static func cacheFile(_ name: String) throws -> URL {
    guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
      throw MetalKitError.invalidArgument("'\(name)' is not a valid file name.")
    }
    return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(name)
  }

  static let pipelineHandlers: [String: Handler] = [
    "createShaderLibrary": .work { args in
      let device = try MetalContext.shared.requireDevice()
      let source = try args.next(String.self)
      let record = try args.optional(LibraryOptionsRecord.self)
      let options = try record.map { try PipelineFactory.compileOptions($0) }
      let useMetal4 = try Metal4.isRequested(record?.compiler)
      do {
        let library =
          useMetal4
          ? try Metal4.makeLibrary(source: source, options: options)
          : try device.makeLibrary(source: source, options: options)
        return add(library, args)
      } catch let error as MetalKitException {
        throw error
      } catch {
        throw MetalKitError.make("ERR_SHADER_COMPILATION", "Metal shader compilation failed:\n\(error.localizedDescription)")
      }
    },
    "createShaderLibraryFromData": .work { args in
      let device = try MetalContext.shared.requireDevice()
      let bytes = try args.next(BinaryArg.self).data
      guard !bytes.isEmpty else {
        throw MetalKitError.invalidArgument("createShaderLibraryFromData: data is empty.")
      }
      do {
        let library = try bytes.withUnsafeBytes { try device.makeLibrary(data: DispatchData(bytes: $0) as dispatch_data_t) }
        return add(library, args)
      } catch {
        throw MetalKitError.invalidArgument("The data is not a metallib for this platform: \(error.localizedDescription)")
      }
    },
    "loadShaderLibrary": .work { args in
      let device = try MetalContext.shared.requireDevice()
      do {
        guard let address = try args.optional(String.self) else {
          return add(try device.makeDefaultLibrary(bundle: .main), args)
        }
        guard let url = URL(string: address), url.isFileURL else {
          throw MetalKitError.invalidArgument("loadShaderLibrary needs a file:// URL of a .metallib or .mtlpackage.")
        }
        return add(try device.makeLibrary(URL: url), args)
      } catch let error as MetalKitException {
        throw error
      } catch {
        throw MetalKitError.invalidArgument("Could not load the shader library: \(error.localizedDescription)")
      }
    },
    "getFunctionConstants": .work { args in
      let library = try MetalStore.shared.libraries.get(try args.next(String.self))
      let name = try args.next(String.self)
      guard let function = library.makeFunction(name: name) else {
        throw MetalKitError.invalidArgument("Function '\(name)' not found in library.")
      }
      return function.functionConstantsDictionary.values.sorted { $0.index < $1.index }.map {
        FunctionConstantResult(
          name: $0.name, index: $0.index, type: PipelineFactory.typeName($0.type), required: $0.required)
      }
    },
    "createComputePipelineState": .work { args in
      try PipelineFactory.makeCompute(
        libraryId: try args.next(), functionName: try args.next(), options: try args.optional(), owner: args.owner)
    },
    "createRenderPipelineState": .work { args in
      try PipelineFactory.makeRender(try args.next(), owner: args.owner)
    },
    "createBinaryArchive": .work { args in
      let device = try MetalContext.shared.requireDevice()
      let descriptor = MTLBinaryArchiveDescriptor()
      if let name = try args.optional(String.self) {
        let url = try cacheFile(name)
        if FileManager.default.fileExists(atPath: url.path) { descriptor.url = url }
      }
      do {
        let archive = try device.makeBinaryArchive(descriptor: descriptor)
        struct Result: Encodable { let id: String; let loadedFromDisk: Bool }
        return Result(id: MetalStore.shared.archives.insert(archive, owner: args.owner), loadedFromDisk: descriptor.url != nil)
      } catch {
        // An archive from another OS version or GPU is not loadable; the app should delete it.
        throw MetalKitError.unsupported("Could not create the binary archive: \(error.localizedDescription)")
      }
    },
    "serializeBinaryArchive": .work { args in
      let archive = try MetalStore.shared.archives.get(try args.next(String.self))
      let url = try cacheFile(try args.next(String.self))
      do {
        try archive.serialize(to: url)
      } catch {
        throw MetalKitError.gpu("Could not write the binary archive: \(error.localizedDescription)")
      }
      return url.absoluteString
    },
    "releaseBinaryArchive": release(\.archives),
  ]
}
