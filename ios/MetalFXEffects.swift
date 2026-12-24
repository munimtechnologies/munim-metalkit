import Foundation
import Metal
import simd

#if canImport(MetalFX) && !os(tvOS)
import MetalFX
#endif

// MARK: - Records

/// `createMetalFXEffect` descriptor. Formats are the formats of the textures passed later.
struct EffectRecord: Decodable {
  var type: String
  var inputWidth: Int
  var inputHeight: Int
  var outputWidth: Int
  var outputHeight: Int
  var colorPixelFormat: String?
  var outputPixelFormat: String?
  var depthPixelFormat: String?
  var motionPixelFormat: String?
  var uiPixelFormat: String?
  var diffuseAlbedoPixelFormat: String?
  var specularAlbedoPixelFormat: String?
  var normalPixelFormat: String?
  var roughnessPixelFormat: String?
  var reactiveMaskPixelFormat: String?
  var colorProcessingMode: String?
  var autoExposure: Bool?
  /// Frame interpolator: the temporal scaler it runs after.
  var scalerId: String?
}

/// A `"metalFX"` pass: the per-frame inputs of an effect.
struct EffectPassRecord: Decodable {
  var effectId: String
  var colorTextureId: String
  var outputTextureId: String
  var depthTextureId: String?
  var motionTextureId: String?
  var previousColorTextureId: String?
  var uiTextureId: String?
  var exposureTextureId: String?
  var reactiveMaskTextureId: String?
  var diffuseAlbedoTextureId: String?
  var specularAlbedoTextureId: String?
  var normalTextureId: String?
  var roughnessTextureId: String?
  var inputContentWidth: Int?
  var inputContentHeight: Int?
  var jitterX: Float?
  var jitterY: Float?
  var motionScaleX: Float?
  var motionScaleY: Float?
  var preExposure: Float?
  var depthReversed: Bool?
  /// Drop the accumulated history (first frame, camera cut).
  var reset: Bool?
  var deltaTime: Float?
  var nearPlane: Float?
  var farPlane: Float?
  var fieldOfView: Float?
  var aspectRatio: Float?
  var worldToViewMatrix: [Float]?
  var viewToClipMatrix: [Float]?
}

// MARK: - Effect

/// A MetalFX scaler or frame interpolator created by JavaScript. The scalers keep frame history, so
/// one object must see the frames of one image stream, in order.
final class MetalFXEffect: @unchecked Sendable {
  typealias Encoder = (EffectPassRecord, MTLCommandBuffer) throws -> Void

  let type: String
  let object: AnyObject
  private let encoder: Encoder
  /// Setting the per-frame properties and encoding must not interleave between submissions.
  private let lock = NSLock()

  private init(type: String, object: AnyObject, encoder: @escaping Encoder) {
    self.type = type
    self.object = object
    self.encoder = encoder
  }

  func encode(_ record: EffectPassRecord, into commandBuffer: MTLCommandBuffer) throws {
    try lock.withLock { try encoder(record, commandBuffer) }
  }

  /// Resolves a texture and checks what MetalFX would otherwise assert on.
  private static func texture(
    _ id: String?, _ name: String, format: MTLPixelFormat, usage: MTLTextureUsage, size: (Int, Int)?
  ) throws -> MTLTexture {
    guard let id else { throw MetalKitError.invalidArgument("This MetalFX effect needs a \(name).") }
    let texture = try MetalStore.shared.textures.get(id)
    guard texture.pixelFormat == format else {
      throw MetalKitError.invalidArgument(
        "\(name) is \(MetalParsing.pixelFormatName(texture.pixelFormat)) but the effect was created for "
          + "\(MetalParsing.pixelFormatName(format)).")
    }
    guard texture.usage.isSuperset(of: usage) else {
      throw MetalKitError.invalidArgument("\(name) needs the usage \(usageNames(usage).joined(separator: ", ")).")
    }
    if let size, texture.width < size.0 || texture.height < size.1 {
      throw MetalKitError.invalidArgument("\(name) is smaller than \(size.0)x\(size.1).")
    }
    return texture
  }

  private static func outputTexture(
    _ id: String, format: MTLPixelFormat, usage: MTLTextureUsage, size: (Int, Int)
  ) throws -> MTLTexture {
    let output = try texture(id, "outputTextureId", format: format, usage: usage, size: size)
    guard output.storageMode == .private else {
      throw MetalKitError.invalidArgument("outputTextureId must be a texture with 'Private' storage.")
    }
    return output
  }

  static func usageNames(_ usage: MTLTextureUsage) -> [String] {
    var names: [String] = []
    if usage.contains(.shaderRead) { names.append("ShaderRead") }
    if usage.contains(.shaderWrite) { names.append("ShaderWrite") }
    if usage.contains(.renderTarget) { names.append("RenderTarget") }
    if usage.contains(.pixelFormatView) { names.append("PixelFormatView") }
    return names
  }

  private static func matrix(_ values: [Float]?, _ name: String) throws -> simd_float4x4 {
    guard let values else { return matrix_identity_float4x4 }
    guard values.count == 16 else { throw MetalKitError.invalidArgument("\(name) needs 16 numbers (column-major).") }
    return simd_float4x4(
      SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
      SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15]))
  }

  static func make(_ record: EffectRecord, device: MTLDevice) throws -> MetalFXEffect {
    for value in [record.inputWidth, record.inputHeight, record.outputWidth, record.outputHeight] where value < 1 {
      throw MetalKitError.invalidArgument("Effect sizes must be greater than 0.")
    }
    #if canImport(MetalFX) && !os(tvOS)
    func format(_ name: String?, _ fallback: MTLPixelFormat) throws -> MTLPixelFormat {
      return try name.map { try MetalParsing.pixelFormat($0) } ?? fallback
    }
    let color = try format(record.colorPixelFormat, .rgba16Float)
    let output = try format(record.outputPixelFormat, color)
    let depth = try format(record.depthPixelFormat, .depth32Float)
    let motion = try format(record.motionPixelFormat, .rg16Float)
    let input = (record.inputWidth, record.inputHeight)
    let target = (record.outputWidth, record.outputHeight)
    func failed(_ what: String) -> MetalKitException {
      return MetalKitError.unsupported(
        "MetalFX could not create a \(what) for \(MetalParsing.pixelFormatName(color)) \(input.0)x\(input.1) -> "
          + "\(target.0)x\(target.1).")
    }
    func require(_ supported: Bool, _ what: String) throws {
      guard supported else { throw MetalKitError.unsupported("MetalFX \(what) is not supported by \(device.name).") }
    }

    switch record.type {
    case "SpatialScaler":
      try require(MTLFXSpatialScalerDescriptor.supportsDevice(device), "spatial scaling")
      let descriptor = MTLFXSpatialScalerDescriptor()
      descriptor.inputWidth = input.0
      descriptor.inputHeight = input.1
      descriptor.outputWidth = target.0
      descriptor.outputHeight = target.1
      descriptor.colorTextureFormat = color
      descriptor.outputTextureFormat = output
      switch record.colorProcessingMode {
      case nil: descriptor.colorProcessingMode = SpatialUpscaler.colorProcessingMode(color)
      case "Perceptual": descriptor.colorProcessingMode = .perceptual
      case "Linear": descriptor.colorProcessingMode = .linear
      case "HDR": descriptor.colorProcessingMode = .hdr
      case let other?: throw MetalKitError.invalidArgument("Unknown colorProcessingMode '\(other)'.")
      }
      guard let scaler = descriptor.makeSpatialScaler(device: device) else { throw failed("spatial scaler") }
      return MetalFXEffect(type: record.type, object: scaler) { pass, commandBuffer in
        scaler.colorTexture = try texture(
          pass.colorTextureId, "colorTextureId", format: color, usage: scaler.colorTextureUsage, size: nil)
        scaler.outputTexture = try outputTexture(
          pass.outputTextureId, format: output, usage: scaler.outputTextureUsage, size: target)
        scaler.inputContentWidth = min(pass.inputContentWidth ?? input.0, input.0)
        scaler.inputContentHeight = min(pass.inputContentHeight ?? input.1, input.1)
        scaler.encode(commandBuffer: commandBuffer)
      }

    case "TemporalScaler":
      try require(MTLFXTemporalScalerDescriptor.supportsDevice(device), "temporal scaling")
      let descriptor = MTLFXTemporalScalerDescriptor()
      descriptor.inputWidth = input.0
      descriptor.inputHeight = input.1
      descriptor.outputWidth = target.0
      descriptor.outputHeight = target.1
      descriptor.colorTextureFormat = color
      descriptor.outputTextureFormat = output
      descriptor.depthTextureFormat = depth
      descriptor.motionTextureFormat = motion
      descriptor.isAutoExposureEnabled = record.autoExposure ?? false
      let reactive = try record.reactiveMaskPixelFormat.map { try MetalParsing.pixelFormat($0) }
      if let reactive {
        guard #available(iOS 17.4, macOS 14.4, *) else {
          throw MetalKitError.unsupported("Reactive masks need iOS 17.4 or newer.")
        }
        descriptor.isReactiveMaskTextureEnabled = true
        descriptor.reactiveMaskTextureFormat = reactive
      }
      guard let scaler = descriptor.makeTemporalScaler(device: device) else { throw failed("temporal scaler") }
      return MetalFXEffect(type: record.type, object: scaler) { pass, commandBuffer in
        scaler.colorTexture = try texture(
          pass.colorTextureId, "colorTextureId", format: color, usage: scaler.colorTextureUsage, size: input)
        scaler.depthTexture = try texture(
          pass.depthTextureId, "depthTextureId", format: depth, usage: scaler.depthTextureUsage, size: input)
        scaler.motionTexture = try texture(
          pass.motionTextureId, "motionTextureId", format: motion, usage: scaler.motionTextureUsage, size: input)
        scaler.outputTexture = try outputTexture(
          pass.outputTextureId, format: output, usage: scaler.outputTextureUsage, size: target)
        scaler.exposureTexture = try pass.exposureTextureId.map { try MetalStore.shared.textures.get($0) }
        if let reactive, #available(iOS 17.4, macOS 14.4, *) {
          scaler.reactiveMaskTexture = try texture(
            pass.reactiveMaskTextureId, "reactiveMaskTextureId", format: reactive, usage: .shaderRead, size: input)
        }
        scaler.inputContentWidth = min(pass.inputContentWidth ?? input.0, input.0)
        scaler.inputContentHeight = min(pass.inputContentHeight ?? input.1, input.1)
        scaler.jitterOffsetX = pass.jitterX ?? 0
        scaler.jitterOffsetY = pass.jitterY ?? 0
        scaler.motionVectorScaleX = pass.motionScaleX ?? 1
        scaler.motionVectorScaleY = pass.motionScaleY ?? 1
        scaler.preExposure = pass.preExposure ?? 1
        scaler.isDepthReversed = pass.depthReversed ?? false
        scaler.reset = pass.reset ?? false
        scaler.encode(commandBuffer: commandBuffer)
      }

    case "TemporalDenoisedScaler":
      #if compiler(>=6.2) && !targetEnvironment(simulator)
      guard #available(iOS 26, macOS 26, *) else {
        throw MetalKitError.unsupported("Denoised upscaling needs iOS 26 or newer.")
      }
      try require(MTLFXTemporalDenoisedScalerDescriptor.supportsDevice(device), "denoised upscaling")
      let diffuse = try format(record.diffuseAlbedoPixelFormat, .rgba8Unorm)
      let specular = try format(record.specularAlbedoPixelFormat, .rgba8Unorm)
      let normal = try format(record.normalPixelFormat, .rgba16Float)
      let roughness = try format(record.roughnessPixelFormat, .r8Unorm)
      let descriptor = MTLFXTemporalDenoisedScalerDescriptor()
      descriptor.inputWidth = input.0
      descriptor.inputHeight = input.1
      descriptor.outputWidth = target.0
      descriptor.outputHeight = target.1
      descriptor.colorTextureFormat = color
      descriptor.outputTextureFormat = output
      descriptor.depthTextureFormat = depth
      descriptor.motionTextureFormat = motion
      descriptor.diffuseAlbedoTextureFormat = diffuse
      descriptor.specularAlbedoTextureFormat = specular
      descriptor.normalTextureFormat = normal
      descriptor.roughnessTextureFormat = roughness
      descriptor.isAutoExposureEnabled = record.autoExposure ?? false
      guard let scaler = descriptor.makeTemporalDenoisedScaler(device: device) else { throw failed("denoised scaler") }
      return MetalFXEffect(type: record.type, object: scaler) { pass, commandBuffer in
        scaler.colorTexture = try texture(
          pass.colorTextureId, "colorTextureId", format: color, usage: scaler.colorTextureUsage, size: input)
        scaler.depthTexture = try texture(
          pass.depthTextureId, "depthTextureId", format: depth, usage: scaler.depthTextureUsage, size: input)
        scaler.motionTexture = try texture(
          pass.motionTextureId, "motionTextureId", format: motion, usage: scaler.motionTextureUsage, size: input)
        scaler.diffuseAlbedoTexture = try texture(
          pass.diffuseAlbedoTextureId, "diffuseAlbedoTextureId", format: diffuse,
          usage: scaler.diffuseAlbedoTextureUsage, size: input)
        scaler.specularAlbedoTexture = try texture(
          pass.specularAlbedoTextureId, "specularAlbedoTextureId", format: specular,
          usage: scaler.specularAlbedoTextureUsage, size: input)
        scaler.normalTexture = try texture(
          pass.normalTextureId, "normalTextureId", format: normal, usage: scaler.normalTextureUsage, size: input)
        scaler.roughnessTexture = try texture(
          pass.roughnessTextureId, "roughnessTextureId", format: roughness, usage: scaler.roughnessTextureUsage,
          size: input)
        scaler.outputTexture = try outputTexture(
          pass.outputTextureId, format: output, usage: scaler.outputTextureUsage, size: target)
        scaler.exposureTexture = try pass.exposureTextureId.map { try MetalStore.shared.textures.get($0) }
        scaler.jitterOffsetX = pass.jitterX ?? 0
        scaler.jitterOffsetY = pass.jitterY ?? 0
        scaler.motionVectorScaleX = pass.motionScaleX ?? 1
        scaler.motionVectorScaleY = pass.motionScaleY ?? 1
        scaler.preExposure = pass.preExposure ?? 1
        scaler.isDepthReversed = pass.depthReversed ?? false
        scaler.shouldResetHistory = pass.reset ?? false
        scaler.worldToViewMatrix = try matrix(pass.worldToViewMatrix, "worldToViewMatrix")
        scaler.viewToClipMatrix = try matrix(pass.viewToClipMatrix, "viewToClipMatrix")
        scaler.encode(commandBuffer: commandBuffer)
      }
      #else
      throw MetalKitError.unsupported("Denoised upscaling needs a device build with the iOS 26 SDK.")
      #endif

    case "FrameInterpolator":
      #if compiler(>=6.2) && !targetEnvironment(simulator)
      guard #available(iOS 26, macOS 26, *) else {
        throw MetalKitError.unsupported("Frame interpolation needs iOS 26 or newer.")
      }
      try require(MTLFXFrameInterpolatorDescriptor.supportsDevice(device), "frame interpolation")
      let ui = try format(record.uiPixelFormat, .invalid)
      let descriptor = MTLFXFrameInterpolatorDescriptor()
      descriptor.inputWidth = input.0
      descriptor.inputHeight = input.1
      descriptor.outputWidth = target.0
      descriptor.outputHeight = target.1
      descriptor.colorTextureFormat = color
      descriptor.outputTextureFormat = output
      descriptor.depthTextureFormat = depth
      descriptor.motionTextureFormat = motion
      descriptor.uiTextureFormat = ui
      if let id = record.scalerId {
        guard let scaler = try MetalStore.shared.effects.get(id).object as? any MTLFXFrameInterpolatableScaler else {
          throw MetalKitError.invalidArgument("scalerId must be a TemporalScaler or TemporalDenoisedScaler effect.")
        }
        descriptor.scaler = scaler
      }
      guard let interpolator = descriptor.makeFrameInterpolator(device: device) else {
        throw failed("frame interpolator")
      }
      return MetalFXEffect(type: record.type, object: interpolator) { pass, commandBuffer in
        interpolator.colorTexture = try texture(
          pass.colorTextureId, "colorTextureId", format: color, usage: interpolator.colorTextureUsage, size: target)
        interpolator.prevColorTexture = try texture(
          pass.previousColorTextureId, "previousColorTextureId", format: color, usage: interpolator.colorTextureUsage,
          size: target)
        interpolator.depthTexture = try texture(
          pass.depthTextureId, "depthTextureId", format: depth, usage: interpolator.depthTextureUsage, size: input)
        interpolator.motionTexture = try texture(
          pass.motionTextureId, "motionTextureId", format: motion, usage: interpolator.motionTextureUsage, size: input)
        interpolator.outputTexture = try outputTexture(
          pass.outputTextureId, format: output, usage: interpolator.outputTextureUsage, size: target)
        if ui != .invalid {
          interpolator.uiTexture = try texture(
            pass.uiTextureId, "uiTextureId", format: ui, usage: interpolator.uiTextureUsage, size: target)
        }
        interpolator.jitterOffsetX = pass.jitterX ?? 0
        interpolator.jitterOffsetY = pass.jitterY ?? 0
        interpolator.motionVectorScaleX = pass.motionScaleX ?? 1
        interpolator.motionVectorScaleY = pass.motionScaleY ?? 1
        interpolator.deltaTime = pass.deltaTime ?? 1.0 / 60
        interpolator.nearPlane = pass.nearPlane ?? 0.1
        interpolator.farPlane = pass.farPlane ?? 1000
        interpolator.fieldOfView = pass.fieldOfView ?? 60
        interpolator.aspectRatio = pass.aspectRatio ?? Float(target.0) / Float(target.1)
        interpolator.isDepthReversed = pass.depthReversed ?? false
        interpolator.shouldResetHistory = pass.reset ?? false
        interpolator.encode(commandBuffer: commandBuffer)
      }
      #else
      throw MetalKitError.unsupported("Frame interpolation needs a device build with the iOS 26 SDK.")
      #endif

    default:
      throw MetalKitError.invalidArgument("Unknown MetalFX effect type '\(record.type)'.")
    }
    #else
    throw MetalKitError.unsupported("MetalFX is not available in this build (Simulator or tvOS).")
    #endif
  }
}

extension ExtendedAPI {
  static let effectHandlers: [String: Handler] = [
    "createMetalFXEffect": .work { args in
      let record = try args.next(EffectRecord.self)
      let effect = try MetalFXEffect.make(record, device: try MetalContext.shared.requireDevice())
      return IdResult(id: MetalStore.shared.effects.insert(effect, owner: args.owner))
    },
    "releaseMetalFXEffect": release(\.effects),
  ]
}
