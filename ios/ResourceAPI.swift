import Foundation
import Metal
import MetalKit

// MARK: - Records

struct TextureRecord: Decodable {
  var width: Int?
  var height: Int?
  var pixelFormat: String?
  var usage: StringList?
  var mipmapLevelCount: Int?
  var sampleCount: Int?
  var arrayLength: Int?
  var depth: Int?
  var storageMode: String?
  var textureType: String?
  var heapId: String?
  var bufferId: String?
  var bufferOffset: Int?
  var bytesPerRow: Int?
  var label: String?
}

struct TextureViewRecord: Decodable {
  var textureId: String
  var pixelFormat: String?
  var textureType: String?
  var mipmapLevel: Int?
  var mipmapLevelCount: Int?
  var slice: Int?
  var sliceCount: Int?
  var swizzle: [String]?
}

struct TextureLoadRecord: Decodable {
  /// Decode as sRGB. Defaults to false so texel values match the file bytes.
  var srgb: Bool?
  var storageMode: String?
  var generateMipmaps: Bool?
  var usage: StringList?
  var origin: String?
  var cubeLayout: String?
}

struct BufferRecord: Decodable {
  var length: Int?
  var options: String?
  var heapId: String?
  var label: String?
}

struct SamplerRecord: Decodable {
  var minFilter: String?
  var magFilter: String?
  var mipFilter: String?
  var addressModeU: String?
  var addressModeV: String?
  var addressModeW: String?
  var maxAnisotropy: Int?
  var lodMinClamp: Float?
  var lodMaxClamp: Float?
  var compareFunction: String?
  var normalizedCoordinates: Bool?
  var borderColor: String?
}

struct StencilRecord: Decodable {
  var compareFunction: String?
  var stencilFailureOperation: String?
  var depthFailureOperation: String?
  var depthStencilPassOperation: String?
  var readMask: UInt32?
  var writeMask: UInt32?
}

struct DepthStencilRecord: Decodable {
  var depthCompareFunction: String?
  var depthWriteEnabled: Bool?
  var frontFaceStencil: StencilRecord?
  var backFaceStencil: StencilRecord?
}

struct HeapRecord: Decodable {
  var size: Int?
  var storageMode: String?
  var hazardTracking: Bool?
  /// Sizes the heap to fit these resources.
  var textures: [TextureRecord]?
  var buffers: [BufferRecord]?
}

struct ArgumentEntryRecord: Decodable {
  var bufferId: String?
  var offset: Int?
  var textureId: String?
  var samplerId: String?
  var accelerationStructureId: String?
  var indirectCommandBufferId: String?
  /// The GPU only reads this resource. Defaults to true for textures without ShaderWrite usage.
  var readOnly: Bool?
}

// MARK: - Results

struct IdResult: Encodable { let id: String }

struct TextureResult: Encodable {
  let id: String
  let width: Int
  let height: Int
  let pixelFormat: String
  let mipmapLevelCount: Int
  let sampleCount: Int
  let arrayLength: Int
  let depth: Int
  let storageMode: String
  let textureType: String

  init(_ texture: MTLTexture, id: String) {
    self.id = id
    width = texture.width
    height = texture.height
    pixelFormat = MetalParsing.pixelFormatName(texture.pixelFormat)
    mipmapLevelCount = texture.mipmapLevelCount
    sampleCount = texture.sampleCount
    arrayLength = texture.arrayLength
    depth = texture.depth
    storageMode = texture.storageMode == .private ? "Private" : "Shared"
    textureType = MetalParsing.textureTypeName(texture.textureType)
  }
}

struct BufferResult: Encodable {
  let id: String
  let length: Int
  let storageMode: String

  init(_ buffer: MTLBuffer, id: String) {
    self.id = id
    length = buffer.length
    storageMode = buffer.storageMode == .private ? "Private" : "Shared"
  }
}

struct HeapResult: Encodable {
  let id: String
  let size: Int
  let usedSize: Int
  let maxAvailableSize: Int
  let currentAllocatedSize: Int
  let storageMode: String

  init(_ heap: MTLHeap, id: String) {
    self.id = id
    size = heap.size
    usedSize = heap.usedSize
    maxAvailableSize = heap.maxAvailableSize(alignment: 256)
    currentAllocatedSize = heap.currentAllocatedSize
    storageMode = heap.storageMode == .private ? "Private" : "Shared"
  }
}

/// What an argument buffer points to. Metal does not track resources reached through a pointer, so
/// the encoder must be told about them whenever the buffer is bound.
struct ArgumentBufferEntry {
  var read: [MTLResource] = []
  var write: [MTLResource] = []
  /// Samplers are not resources; they only need to stay alive.
  var samplers: [MTLSamplerState] = []
}

// MARK: - Parsing

extension MetalParsing {
  static func textureType(_ name: String) throws -> MTLTextureType {
    switch name {
    case "1D": return .type1D
    case "2D": return .type2D
    case "2DArray": return .type2DArray
    case "2DMultisample": return .type2DMultisample
    case "2DMultisampleArray": return .type2DMultisampleArray
    case "3D": return .type3D
    case "Cube": return .typeCube
    case "CubeArray": return .typeCubeArray
    case "TextureBuffer": return .typeTextureBuffer
    default: throw MetalKitError.invalidArgument("Unknown texture type '\(name)'.")
    }
  }

  static func textureTypeName(_ type: MTLTextureType) -> String {
    switch type {
    case .type1D: return "1D"
    case .type2DArray: return "2DArray"
    case .type2DMultisample: return "2DMultisample"
    case .type2DMultisampleArray: return "2DMultisampleArray"
    case .type3D: return "3D"
    case .typeCube: return "Cube"
    case .typeCubeArray: return "CubeArray"
    case .typeTextureBuffer: return "TextureBuffer"
    default: return "2D"
    }
  }

  static func compareFunction(_ name: String?, default fallback: MTLCompareFunction) throws -> MTLCompareFunction {
    switch name {
    case nil: return fallback
    case "Never": return .never
    case "Less": return .less
    case "Equal": return .equal
    case "LessEqual": return .lessEqual
    case "Greater": return .greater
    case "NotEqual": return .notEqual
    case "GreaterEqual": return .greaterEqual
    case "Always": return .always
    case let other?: throw MetalKitError.invalidArgument("Unknown compare function '\(other)'.")
    }
  }

  static func stencilOperation(_ name: String?) throws -> MTLStencilOperation {
    switch name {
    case nil, "Keep": return .keep
    case "Zero": return .zero
    case "Replace": return .replace
    case "IncrementClamp": return .incrementClamp
    case "DecrementClamp": return .decrementClamp
    case "Invert": return .invert
    case "IncrementWrap": return .incrementWrap
    case "DecrementWrap": return .decrementWrap
    case let other?: throw MetalKitError.invalidArgument("Unknown stencil operation '\(other)'.")
    }
  }

  static func filter(_ name: String?) throws -> MTLSamplerMinMagFilter {
    switch name {
    case nil, "Nearest": return .nearest
    case "Linear": return .linear
    case let other?: throw MetalKitError.invalidArgument("Unknown filter '\(other)'.")
    }
  }

  static func mipFilter(_ name: String?) throws -> MTLSamplerMipFilter {
    switch name {
    case nil, "NotMipmapped": return .notMipmapped
    case "Nearest": return .nearest
    case "Linear": return .linear
    case let other?: throw MetalKitError.invalidArgument("Unknown mip filter '\(other)'.")
    }
  }

  static func addressMode(_ name: String?) throws -> MTLSamplerAddressMode {
    switch name {
    case nil, "ClampToEdge": return .clampToEdge
    case "Repeat": return .repeat
    case "MirrorRepeat": return .mirrorRepeat
    case "ClampToZero": return .clampToZero
    case "MirrorClampToEdge": return .mirrorClampToEdge
    case "ClampToBorderColor": return .clampToBorderColor
    case let other?: throw MetalKitError.invalidArgument("Unknown address mode '\(other)'.")
    }
  }

  static func swizzle(_ name: String) throws -> MTLTextureSwizzle {
    switch name {
    case "Red": return .red
    case "Green": return .green
    case "Blue": return .blue
    case "Alpha": return .alpha
    case "Zero": return .zero
    case "One": return .one
    default: throw MetalKitError.invalidArgument("Unknown swizzle '\(name)'.")
    }
  }
}

// MARK: - Textures

enum TextureFactory {
  static func descriptor(_ record: TextureRecord, device: MTLDevice) throws -> MTLTextureDescriptor {
    let width = record.width ?? 0
    let depth = record.depth ?? 1
    let arrayLength = record.arrayLength ?? 1
    let sampleCount = record.sampleCount ?? 1
    let mipmaps = record.mipmapLevelCount ?? 1
    let type: MTLTextureType
    if let name = record.textureType {
      type = try MetalParsing.textureType(name)
    } else if depth > 1 {
      type = .type3D
    } else if sampleCount > 1 {
      type = arrayLength > 1 ? .type2DMultisampleArray : .type2DMultisample
    } else {
      type = arrayLength > 1 ? .type2DArray : .type2D
    }
    let isFlat = type == .type1D || type == .typeTextureBuffer
    let height = record.height ?? (isFlat ? 1 : 0)
    guard width > 0, height > 0, depth > 0, arrayLength > 0 else {
      throw MetalKitError.invalidArgument("Texture width, height, depth and arrayLength must be greater than 0.")
    }
    let widest = type == .typeTextureBuffer ? 1 << 28 : (type == .type3D ? 2048 : 16384)
    guard width <= widest, height <= widest, depth <= 2048, arrayLength <= 2048 else {
      throw MetalKitError.invalidArgument(
        "The texture is too large: at most \(widest) texels per side, 2048 slices and a depth of 2048.")
    }
    if isFlat, height != 1 {
      throw MetalKitError.invalidArgument("\(MetalParsing.textureTypeName(type)) textures must have a height of 1.")
    }
    if type == .typeCube || type == .typeCubeArray, width != height {
      throw MetalKitError.invalidArgument("Cube textures must be square.")
    }
    if depth > 1, type != .type3D {
      throw MetalKitError.invalidArgument("depth is only valid for 3D textures.")
    }
    let isMultisample = type == .type2DMultisample || type == .type2DMultisampleArray
    if isMultisample != (sampleCount > 1) {
      throw MetalKitError.invalidArgument("sampleCount above 1 and a multisample textureType must be used together.")
    }
    if arrayLength > 1, ![.type2DArray, .type2DMultisampleArray, .typeCubeArray].contains(type) {
      throw MetalKitError.invalidArgument("arrayLength above 1 needs an array texture type.")
    }

    let format = try MetalParsing.pixelFormat(record.pixelFormat ?? "RGBA8Unorm")
    guard format != .invalid else {
      throw MetalKitError.invalidArgument("pixelFormat must not be 'Invalid'.")
    }
    let info = PixelFormats.info(format)
    if info?.name.hasPrefix("BC") == true, !device.supportsBCTextureCompression {
      throw MetalKitError.unsupported("\(device.name) does not support BC texture compression.")
    }
    guard sampleCount >= 1, device.supportsTextureSampleCount(sampleCount) else {
      throw MetalKitError.unsupported("sampleCount \(sampleCount) is not supported by \(device.name).")
    }
    let maxLevels = isFlat ? 1 : Int(log2(Double(max(width, height, depth)))) + 1
    guard mipmaps >= 1, mipmaps <= maxLevels else {
      throw MetalKitError.invalidArgument("mipmapLevelCount must be between 1 and \(maxLevels) for this size.")
    }

    let descriptor = MTLTextureDescriptor()
    descriptor.textureType = type
    descriptor.pixelFormat = format
    descriptor.width = width
    descriptor.height = height
    descriptor.depth = depth
    descriptor.arrayLength = arrayLength
    descriptor.mipmapLevelCount = mipmaps
    descriptor.sampleCount = sampleCount
    descriptor.usage = try MetalParsing.textureUsage(record.usage?.values ?? ["ShaderRead"])
    if info?.isCompressed == true, !descriptor.usage.isDisjoint(with: [.shaderWrite, .renderTarget]) {
      throw MetalKitError.unsupported("Compressed textures cannot be written by shaders or rendered into.")
    }

    // Depth/stencil and multisample textures cannot be CPU-accessible on Apple GPUs.
    if MetalParsing.isDepthOrStencil(format) || sampleCount > 1 {
      if record.storageMode == "Shared" {
        throw MetalKitError.unsupported("Depth/stencil and multisample textures must use 'Private' storage.")
      }
      _ = try MetalParsing.textureStorageMode(record.storageMode)
      descriptor.storageMode = .private
    } else {
      // Shared by default: Apple-silicon GPUs have unified memory, so the CPU can upload/read directly.
      descriptor.storageMode = try MetalParsing.textureStorageMode(record.storageMode)
    }
    return descriptor
  }

  static func make(_ record: TextureRecord) throws -> MTLTexture {
    let device = try MetalContext.shared.requireDevice()
    let descriptor = try descriptor(record, device: device)
    let texture: MTLTexture?
    if let bufferId = record.bufferId {
      let buffer = try MetalStore.shared.buffers.get(bufferId)
      let offset = record.bufferOffset ?? 0
      guard let info = PixelFormats.info(descriptor.pixelFormat), info.blockBytes > 0, !info.isCompressed else {
        throw MetalKitError.unsupported("Buffer-backed textures need an uncompressed color format.")
      }
      guard descriptor.textureType == .type2D || descriptor.textureType == .typeTextureBuffer else {
        throw MetalKitError.invalidArgument("Buffer-backed textures must be '2D' or 'TextureBuffer'.")
      }
      let isTexelBuffer = descriptor.textureType == .typeTextureBuffer
      let alignment =
        isTexelBuffer
        ? device.minimumTextureBufferAlignment(for: descriptor.pixelFormat)
        : device.minimumLinearTextureAlignment(for: descriptor.pixelFormat)
      let packed = descriptor.width * info.blockBytes
      let bytesPerRow = record.bytesPerRow ?? (packed + alignment - 1) / alignment * alignment
      guard offset % alignment == 0, bytesPerRow % alignment == 0 || isTexelBuffer, bytesPerRow >= packed else {
        throw MetalKitError.invalidArgument(
          "bufferOffset and bytesPerRow must be multiples of \(alignment), and bytesPerRow at least \(packed).")
      }
      let needed = isTexelBuffer ? packed : bytesPerRow * descriptor.height
      try checkRange(offset, needed, in: buffer.length, "Buffer-backed texture")
      descriptor.resourceOptions = buffer.resourceOptions
      texture = buffer.makeTexture(descriptor: descriptor, offset: offset, bytesPerRow: bytesPerRow)
    } else {
      if descriptor.textureType == .typeTextureBuffer {
        throw MetalKitError.invalidArgument("TextureBuffer textures need a bufferId.")
      }
      if let heapId = record.heapId {
        let heap = try MetalStore.shared.heaps.get(heapId)
        guard descriptor.storageMode == heap.storageMode || record.storageMode == nil else {
          throw MetalKitError.invalidArgument("The texture's storageMode must match its heap's.")
        }
        descriptor.storageMode = heap.storageMode
        descriptor.hazardTrackingMode = heap.hazardTrackingMode
        texture = heap.makeTexture(descriptor: descriptor)
        if texture == nil { throw MetalKitError.gpu("The heap has no room for this texture.") }
      } else {
        texture = device.makeTexture(descriptor: descriptor)
      }
    }
    guard let texture else {
      throw MetalKitError.gpu("Failed to create texture.")
    }
    if let label = record.label { texture.label = label }
    return texture
  }

  static func load(data: Data, options: TextureLoadRecord?) throws -> MTLTexture {
    guard !data.isEmpty else {
      throw MetalKitError.invalidArgument("loadTextureFromData: data is empty.")
    }
    let device = try MetalContext.shared.requireDevice()
    let loader = MTKTextureLoader(device: device)
    let storage = try MetalParsing.textureStorageMode(options?.storageMode)
    var loaderOptions: [MTKTextureLoader.Option: Any] = [
      .SRGB: NSNumber(value: options?.srgb ?? false),
      .textureStorageMode: NSNumber(value: storage.rawValue),
      .textureUsage: NSNumber(value: try MetalParsing.textureUsage(options?.usage?.values ?? ["ShaderRead"]).rawValue),
    ]
    if options?.generateMipmaps == true {
      loaderOptions[.allocateMipmaps] = NSNumber(value: true)
      loaderOptions[.generateMipmaps] = NSNumber(value: true)
    }
    switch options?.origin {
    case nil: break
    case "TopLeft": loaderOptions[.origin] = MTKTextureLoader.Origin.topLeft
    case "BottomLeft": loaderOptions[.origin] = MTKTextureLoader.Origin.bottomLeft
    case "FlippedVertically": loaderOptions[.origin] = MTKTextureLoader.Origin.flippedVertically
    case let other?: throw MetalKitError.invalidArgument("Unknown texture origin '\(other)'.")
    }
    switch options?.cubeLayout {
    case nil: break
    case "Vertical": loaderOptions[.cubeLayout] = MTKTextureLoader.CubeLayout.vertical
    case let other?: throw MetalKitError.invalidArgument("Unknown cube layout '\(other)'.")
    }
    do {
      return try loader.newTexture(data: data, options: loaderOptions)
    } catch {
      throw MetalKitError.invalidArgument("Could not decode image data: \(error.localizedDescription)")
    }
  }

  static func makeView(_ record: TextureViewRecord) throws -> MTLTexture {
    let texture = try MetalStore.shared.textures.get(record.textureId)
    let format = try record.pixelFormat.map { try MetalParsing.pixelFormat($0) } ?? texture.pixelFormat
    let type = try record.textureType.map { try MetalParsing.textureType($0) } ?? texture.textureType
    let level = record.mipmapLevel ?? 0
    let levels = record.mipmapLevelCount ?? (texture.mipmapLevelCount - level)
    let totalSlices = texture.arrayLength * (texture.textureType == .typeCube || texture.textureType == .typeCubeArray ? 6 : 1)
    let slice = record.slice ?? 0
    let slices = record.sliceCount ?? (type == .type2D || type == .type3D ? 1 : totalSlices - slice)
    guard level >= 0, levels > 0, level + levels <= texture.mipmapLevelCount, slice >= 0, slices > 0,
      slice + slices <= totalSlices
    else {
      throw MetalKitError.invalidArgument("The texture view's mip levels or slices are out of range.")
    }
    if format != texture.pixelFormat, !texture.usage.contains(.pixelFormatView) {
      let names = (MetalParsing.pixelFormatName(format), MetalParsing.pixelFormatName(texture.pixelFormat))
      // Only the sRGB twin of a format may be viewed without the usage flag.
      guard names.0.replacingOccurrences(of: "_sRGB", with: "") == names.1.replacingOccurrences(of: "_sRGB", with: "") else {
        throw MetalKitError.invalidArgument(
          "Viewing \(names.1) as \(names.0) needs a texture created with the 'PixelFormatView' usage.")
      }
    }
    if PixelFormats.info(format)?.blockBytes != PixelFormats.info(texture.pixelFormat)?.blockBytes {
      throw MetalKitError.invalidArgument("A texture view's pixel format must have the same size per pixel.")
    }
    var swizzle = MTLTextureSwizzleChannels(red: .red, green: .green, blue: .blue, alpha: .alpha)
    if let names = record.swizzle {
      guard names.count == 4 else { throw MetalKitError.invalidArgument("swizzle needs 4 entries.") }
      let parsed = try names.map { try MetalParsing.swizzle($0) }
      swizzle = MTLTextureSwizzleChannels(red: parsed[0], green: parsed[1], blue: parsed[2], alpha: parsed[3])
    }
    guard
      let view = texture.__newTextureView(
        with: format, textureType: type, levels: NSRange(location: level, length: levels),
        slices: NSRange(location: slice, length: slices), swizzle: swizzle)
    else {
      throw MetalKitError.gpu("Failed to create the texture view.")
    }
    return view
  }
}

// MARK: - Handlers

extension ExtendedAPI {
  private static var store: MetalStore { MetalStore.shared }

  private static func insert(_ texture: MTLTexture, _ args: InvokeArgs) -> TextureResult {
    return TextureResult(texture, id: store.textures.insert(texture, owner: args.owner))
  }

  static func makeBuffer(_ record: BufferRecord) throws -> MTLBuffer {
    let device = try MetalContext.shared.requireDevice()
    let length = record.length ?? 0
    guard length > 0 else {
      throw MetalKitError.invalidArgument("Buffer length must be greater than 0.")
    }
    guard length <= device.maxBufferLength else {
      throw MetalKitError.invalidArgument("Buffer length exceeds maxBufferLength (\(device.maxBufferLength)).")
    }
    let options = try MetalParsing.bufferOptions(record.options)
    let buffer: MTLBuffer?
    if let heapId = record.heapId {
      let heap = try store.heaps.get(heapId)
      guard record.options == nil || options.contains(.storageModePrivate) == (heap.storageMode == .private) else {
        throw MetalKitError.invalidArgument("The buffer's storage mode must match its heap's.")
      }
      buffer = heap.makeBuffer(length: length, options: heap.resourceOptions)
      if buffer == nil { throw MetalKitError.gpu("The heap has no room for a \(length)-byte buffer.") }
    } else {
      buffer = device.makeBuffer(length: length, options: options)
    }
    guard let buffer else {
      throw MetalKitError.gpu("Failed to allocate a \(length)-byte buffer.")
    }
    if let label = record.label { buffer.label = label }
    return buffer
  }

  static let resourceHandlers: [String: Handler] = [
    "createTexture": .work { args in
      insert(try TextureFactory.make(try args.next(TextureRecord.self)), args)
    },
    "createTextureView": .work { args in
      insert(try TextureFactory.makeView(try args.next(TextureViewRecord.self)), args)
    },
    "loadTextureFromData": .work { args in
      let bytes = try args.next(BinaryArg.self)
      return insert(try TextureFactory.load(data: bytes.data, options: try args.optional()), args)
    },
    "loadTextureFromURL": .async { args, reply in
      let address = try args.next(String.self)
      let options = try args.optional(TextureLoadRecord.self)
      fetch(address) { result in
        reply(Result { insert(try TextureFactory.load(data: try result.get(), options: options), args) })
      }
    },
    "createBuffer": .work { args in
      let buffer = try makeBuffer(try args.next(BufferRecord.self))
      return BufferResult(buffer, id: store.buffers.insert(buffer, owner: args.owner))
    },
    "createSamplerState": .work { args in
      let device = try MetalContext.shared.requireDevice()
      let record = try args.next(SamplerRecord.self)
      let descriptor = MTLSamplerDescriptor()
      let modes = [record.addressModeU, record.addressModeV, record.addressModeW]
      if modes.contains("ClampToBorderColor") || modes.contains("MirrorClampToEdge") {
        guard let family = GPUFamilies.appleFamily(7), device.supportsFamily(family) else {
          throw MetalKitError.unsupported("Border colors and MirrorClampToEdge need an Apple A14 / M1 GPU or newer.")
        }
      }
      descriptor.minFilter = try MetalParsing.filter(record.minFilter)
      descriptor.magFilter = try MetalParsing.filter(record.magFilter)
      descriptor.mipFilter = try MetalParsing.mipFilter(record.mipFilter)
      descriptor.sAddressMode = try MetalParsing.addressMode(record.addressModeU)
      descriptor.tAddressMode = try MetalParsing.addressMode(record.addressModeV)
      descriptor.rAddressMode = try MetalParsing.addressMode(record.addressModeW)
      let anisotropy = record.maxAnisotropy ?? 1
      guard (1...16).contains(anisotropy) else {
        throw MetalKitError.invalidArgument("maxAnisotropy must be between 1 and 16.")
      }
      descriptor.maxAnisotropy = anisotropy
      descriptor.lodMinClamp = record.lodMinClamp ?? 0
      descriptor.lodMaxClamp = record.lodMaxClamp ?? .greatestFiniteMagnitude
      descriptor.compareFunction = try MetalParsing.compareFunction(record.compareFunction, default: .never)
      descriptor.normalizedCoordinates = record.normalizedCoordinates ?? true
      switch record.borderColor {
      case nil, "TransparentBlack": descriptor.borderColor = .transparentBlack
      case "OpaqueBlack": descriptor.borderColor = .opaqueBlack
      case "OpaqueWhite": descriptor.borderColor = .opaqueWhite
      case let other?: throw MetalKitError.invalidArgument("Unknown border color '\(other)'.")
      }
      descriptor.supportArgumentBuffers = true
      guard let state = device.makeSamplerState(descriptor: descriptor) else {
        throw MetalKitError.gpu("Failed to create the sampler state.")
      }
      return IdResult(id: store.samplers.insert(state, owner: args.owner))
    },
    "createDepthStencilState": .work { args in
      let device = try MetalContext.shared.requireDevice()
      let record = try args.next(DepthStencilRecord.self)
      let descriptor = MTLDepthStencilDescriptor()
      descriptor.depthCompareFunction = try MetalParsing.compareFunction(record.depthCompareFunction, default: .always)
      descriptor.isDepthWriteEnabled = record.depthWriteEnabled ?? false
      func face(_ stencil: StencilRecord?) throws -> MTLStencilDescriptor? {
        guard let stencil else { return nil }
        let result = MTLStencilDescriptor()
        result.stencilCompareFunction = try MetalParsing.compareFunction(stencil.compareFunction, default: .always)
        result.stencilFailureOperation = try MetalParsing.stencilOperation(stencil.stencilFailureOperation)
        result.depthFailureOperation = try MetalParsing.stencilOperation(stencil.depthFailureOperation)
        result.depthStencilPassOperation = try MetalParsing.stencilOperation(stencil.depthStencilPassOperation)
        result.readMask = stencil.readMask ?? 0xff
        result.writeMask = stencil.writeMask ?? 0xff
        return result
      }
      descriptor.frontFaceStencil = try face(record.frontFaceStencil)
      descriptor.backFaceStencil = try face(record.backFaceStencil ?? record.frontFaceStencil)
      guard let state = device.makeDepthStencilState(descriptor: descriptor) else {
        throw MetalKitError.gpu("Failed to create the depth-stencil state.")
      }
      return IdResult(id: store.depthStencilStates.insert(state, owner: args.owner))
    },
    "createHeap": .work { args in
      let device = try MetalContext.shared.requireDevice()
      let record = try args.next(HeapRecord.self)
      let descriptor = MTLHeapDescriptor()
      descriptor.storageMode = try MetalParsing.textureStorageMode(record.storageMode ?? "Private")
      // Tracked by default: suballocated resources then behave like ordinary ones.
      descriptor.hazardTrackingMode = record.hazardTracking == false ? .untracked : .tracked
      var size = record.size ?? 0
      func add(_ need: MTLSizeAndAlign) {
        size = (size + need.align - 1) / need.align * need.align + need.size
      }
      for texture in record.textures ?? [] {
        let textureDescriptor = try TextureFactory.descriptor(texture, device: device)
        textureDescriptor.storageMode = descriptor.storageMode
        add(device.heapTextureSizeAndAlign(descriptor: textureDescriptor))
      }
      for buffer in record.buffers ?? [] {
        add(device.heapBufferSizeAndAlign(length: buffer.length ?? 0, options: descriptor.resourceOptions))
      }
      guard size > 0 else {
        throw MetalKitError.invalidArgument("createHeap needs a size, or the textures and buffers it must fit.")
      }
      descriptor.size = size
      guard let heap = device.makeHeap(descriptor: descriptor) else {
        throw MetalKitError.gpu("Failed to allocate a \(size)-byte heap.")
      }
      return HeapResult(heap, id: store.heaps.insert(heap, owner: args.owner))
    },
    "getHeapInfo": .work { args in
      let id = try args.next(String.self)
      return HeapResult(try store.heaps.get(id), id: id)
    },
    "createArgumentBuffer": .work { args in
      let device = try MetalContext.shared.requireDevice()
      let entries = try args.next([ArgumentEntryRecord].self)
      guard device.argumentBuffersSupport == .tier2 else {
        throw MetalKitError.unsupported("Argument buffers need a tier 2 GPU (Apple A13 or newer).")
      }
      guard !entries.isEmpty else {
        throw MetalKitError.invalidArgument("createArgumentBuffer needs at least one entry.")
      }
      guard let buffer = device.makeBuffer(length: entries.count * 8, options: .storageModeShared) else {
        throw MetalKitError.gpu("Failed to allocate the argument buffer.")
      }
      // Metal 3 layout: every pointer, texture, sampler and acceleration structure is 8 bytes.
      let slots = buffer.contents().bindMemory(to: UInt64.self, capacity: entries.count)
      var used = ArgumentBufferEntry()
      func track(_ resource: MTLResource, readOnly: Bool) {
        if readOnly { used.read.append(resource) } else { used.write.append(resource) }
      }
      func write(_ id: MTLResourceID, at index: Int) {
        withUnsafeBytes(of: id) { slots[index] = $0.loadUnaligned(as: UInt64.self) }
      }
      for (index, entry) in entries.enumerated() {
        if let id = entry.bufferId {
          let target = try store.buffers.get(id)
          let offset = entry.offset ?? 0
          try checkRange(offset, 1, in: target.length, "Argument buffer entry \(index)")
          slots[index] = target.gpuAddress + UInt64(offset)
          track(target, readOnly: entry.readOnly ?? false)
          if let nested = store.argumentBuffers.find(id) {
            used.read += nested.read
            used.write += nested.write
            used.samplers += nested.samplers
          }
        } else if let id = entry.textureId {
          let texture = try store.textures.get(id)
          write(texture.gpuResourceID, at: index)
          track(texture, readOnly: entry.readOnly ?? !texture.usage.contains(.shaderWrite))
        } else if let id = entry.samplerId {
          let sampler = try store.samplers.get(id)
          write(sampler.gpuResourceID, at: index)
          used.samplers.append(sampler)
        } else if let id = entry.accelerationStructureId {
          let structure = try store.accelerationStructures.get(id)
          write(structure.structure.gpuResourceID, at: index)
          track(structure.structure, readOnly: true)
          used.read += structure.children
        } else if let id = entry.indirectCommandBufferId {
          let commands = try store.indirectCommandBuffers.get(id)
          write(commands.buffer.gpuResourceID, at: index)
          track(commands.buffer, readOnly: entry.readOnly ?? false)
        } else {
          throw MetalKitError.invalidArgument(
            "Argument buffer entry \(index) needs one of bufferId, textureId, samplerId, accelerationStructureId "
              + "or indirectCommandBufferId.")
        }
      }
      let id = store.buffers.insert(buffer, owner: args.owner)
      store.argumentBuffers.set(used, id: id, owner: args.owner)
      return BufferResult(buffer, id: id)
    },
    "createSharedEvent": .work { args in
      let device = try MetalContext.shared.requireDevice()
      guard let event = device.makeSharedEvent() else {
        throw MetalKitError.gpu("Failed to create the shared event.")
      }
      event.signaledValue = try args.optional(UInt64.self) ?? 0
      return IdResult(id: store.events.insert(event, owner: args.owner))
    },
    "getSharedEventValue": .work { args in
      try store.events.get(try args.next(String.self)).signaledValue
    },
    "signalSharedEvent": .work { args in
      let event = try store.events.get(try args.next(String.self))
      let value = try args.next(UInt64.self)
      guard value > event.signaledValue else {
        throw MetalKitError.invalidArgument("Event values must increase (current value \(event.signaledValue)).")
      }
      event.signaledValue = value
      return NoResult()
    },
    "waitForSharedEvent": .async { args, reply in
      let event = try store.events.get(try args.next(String.self))
      let value = try args.next(UInt64.self)
      let timeout = try args.optional(Double.self)
      let once = ReplyOnce(reply)
      event.notify(sharedEventListener, atValue: value) { _, _ in once.send(.success(true)) }
      if let timeout {
        metalWorkQueue.asyncAfter(deadline: .now() + timeout / 1000) { once.send(.success(false)) }
      }
    },
    "exportTexture": .work { args in
      let texture = try store.textures.get(try args.next(String.self))
      let result = try args.optional(ExportRecord.self)?.result ?? "base64"
      return try ImageExport.export(texture: texture, result: result)
    },
    "releaseSamplerState": release(\.samplers),
    "releaseDepthStencilState": release(\.depthStencilStates),
    "releaseHeap": release(\.heaps),
    "releaseSharedEvent": release(\.events),
  ]

  static func release<Value>(_ registry: KeyPath<MetalStore, ResourceRegistry<Value>>) -> Handler {
    return .work { args in
      MetalStore.shared[keyPath: registry].remove(try args.next(String.self))
      return NoResult()
    }
  }

  private static let sharedEventListener = MTLSharedEventListener(
    dispatchQueue: DispatchQueue(label: "munim-metalkit.events", qos: .userInitiated))

  /// Downloads (or reads) a URL and calls back off the main thread.
  static func fetch(_ address: String, completion: @escaping (Result<Data, Error>) -> Void) {
    guard let url = URL(string: address), url.scheme != nil else {
      completion(.failure(MetalKitError.invalidArgument("Invalid URL '\(address)'.")))
      return
    }
    if url.isFileURL {
      completion(Result { try Data(contentsOf: url) })
      return
    }
    URLSession.shared.dataTask(with: url) { data, response, error in
      if let error {
        completion(.failure(error))
      } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
        completion(.failure(MetalKitError.invalidArgument("Downloading '\(address)' failed with HTTP \(http.statusCode).")))
      } else {
        completion(.success(data ?? Data()))
      }
    }.resume()
  }
}

struct ExportRecord: Decodable { var result: String? }

/// Lets the first of several racing callbacks answer.
final class ReplyOnce: @unchecked Sendable {
  private let lock = NSLock()
  private var reply: InvokeReply?
  init(_ reply: @escaping InvokeReply) { self.reply = reply }
  func send(_ result: Result<any Encodable, Error>) {
    let target = lock.withLock { () -> InvokeReply? in
      defer { reply = nil }
      return reply
    }
    target?(result)
  }
}
