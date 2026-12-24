import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

/// CPU <-> texture copies for one mip level and slice, for every color format with a packed layout
/// (including block-compressed ones) and for 2D, 2D-array, cube and 3D textures.
enum TextureTransfer {
  struct Layout {
    let region: MTLRegion
    let bytesPerRow: Int
    let bytesPerImage: Int
    var byteCount: Int { bytesPerImage * region.size.depth }
  }

  static func layout(
    _ texture: MTLTexture, region: TextureRegionRecord, options: TextureTransferOptionsRecord
  ) throws -> Layout {
    guard texture.sampleCount == 1, texture.textureType != .typeTextureBuffer else {
      throw MetalKitError.unsupported("Multisample and buffer textures cannot be uploaded or read back.")
    }
    guard let info = PixelFormats.info(texture.pixelFormat), info.blockBytes > 0 else {
      throw MetalKitError.unsupported(
        "Pixel format \(MetalParsing.pixelFormatName(texture.pixelFormat)) cannot be uploaded or read back.")
    }
    let level = options.mipmapLevel
    let isCube = texture.textureType == .typeCube || texture.textureType == .typeCubeArray
    guard level >= 0, level < texture.mipmapLevelCount, options.slice >= 0,
      options.slice < texture.arrayLength * (isCube ? 6 : 1)
    else {
      throw MetalKitError.invalidArgument("mipmapLevel or slice is out of range.")
    }
    let full = (
      width: max(1, texture.width >> level), height: max(1, texture.height >> level),
      depth: max(1, texture.depth >> level)
    )
    let width = region.width ?? (full.width - region.x)
    let height = region.height ?? (full.height - region.y)
    let depth = region.depth ?? (full.depth - region.z)
    guard region.x >= 0, region.y >= 0, region.z >= 0, width > 0, height > 0, depth > 0,
      region.x + width <= full.width, region.y + height <= full.height, region.z + depth <= full.depth
    else {
      throw MetalKitError.invalidArgument(
        "Region (\(region.x), \(region.y), \(width)x\(height)) is outside the \(full.width)x\(full.height) mip level.")
    }
    guard region.x % info.blockWidth == 0, region.y % info.blockHeight == 0 else {
      throw MetalKitError.invalidArgument("The region must start on a \(info.blockWidth)x\(info.blockHeight) block.")
    }
    let packed = (width + info.blockWidth - 1) / info.blockWidth * info.blockBytes
    let bytesPerRow = options.bytesPerRow ?? packed
    guard bytesPerRow >= packed, bytesPerRow % info.blockBytes == 0 else {
      throw MetalKitError.invalidArgument("bytesPerRow must be >= \(packed) and a multiple of \(info.blockBytes).")
    }
    return Layout(
      region: MTLRegion(
        origin: MTLOrigin(x: region.x, y: region.y, z: region.z),
        size: MTLSize(width: width, height: height, depth: depth)),
      bytesPerRow: bytesPerRow,
      bytesPerImage: bytesPerRow * ((height + info.blockHeight - 1) / info.blockHeight))
  }

  static func upload(_ texture: MTLTexture, from base: UnsafeRawPointer, count: Int, layout: Layout, options: TextureTransferOptionsRecord) throws {
    guard count >= layout.byteCount else {
      throw MetalKitError.invalidArgument("updateTexture needs \(layout.byteCount) bytes for this region but got \(count).")
    }
    if texture.storageMode != .private {
      texture.replace(
        region: layout.region, mipmapLevel: options.mipmapLevel, slice: options.slice, withBytes: base,
        bytesPerRow: layout.bytesPerRow, bytesPerImage: layout.bytesPerImage)
      return
    }
    let staging = try GPUTransfer.staging(length: layout.byteCount, copying: base)
    try GPUTransfer.runBlit {
      $0.copy(
        from: staging, sourceOffset: 0, sourceBytesPerRow: layout.bytesPerRow, sourceBytesPerImage: layout.bytesPerImage,
        sourceSize: layout.region.size, to: texture, destinationSlice: options.slice,
        destinationLevel: options.mipmapLevel, destinationOrigin: layout.region.origin)
    }
  }

  static func read(_ texture: MTLTexture, into base: UnsafeMutableRawPointer, layout: Layout, options: TextureTransferOptionsRecord) throws {
    if texture.storageMode != .private {
      texture.getBytes(
        base, bytesPerRow: layout.bytesPerRow, bytesPerImage: layout.bytesPerImage, from: layout.region,
        mipmapLevel: options.mipmapLevel, slice: options.slice)
      return
    }
    let staging = try GPUTransfer.staging(length: layout.byteCount)
    try GPUTransfer.runBlit {
      $0.copy(
        from: texture, sourceSlice: options.slice, sourceLevel: options.mipmapLevel, sourceOrigin: layout.region.origin,
        sourceSize: layout.region.size, to: staging, destinationOffset: 0, destinationBytesPerRow: layout.bytesPerRow,
        destinationBytesPerImage: layout.bytesPerImage)
    }
    base.copyMemory(from: staging.contents(), byteCount: layout.byteCount)
  }
}

enum GPUTransfer {
  /// Runs a blit pass synchronously and surfaces GPU errors.
  static func runBlit(_ encode: (MTLBlitCommandEncoder) -> Void) throws {
    let queue = try MetalContext.shared.requireQueue()
    guard let commandBuffer = queue.makeCommandBuffer(), let blit = commandBuffer.makeBlitCommandEncoder() else {
      throw MetalKitError.gpu("Failed to create a blit command encoder.")
    }
    encode(blit)
    blit.endEncoding()
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    if commandBuffer.status == .error {
      throw MetalKitError.gpu("Blit failed: \(commandBuffer.error?.localizedDescription ?? "unknown error")")
    }
  }

  static func staging(length: Int, copying bytes: UnsafeRawPointer? = nil) throws -> MTLBuffer {
    let device = try MetalContext.shared.requireDevice()
    let buffer: MTLBuffer? =
      if let bytes {
        device.makeBuffer(bytes: bytes, length: length, options: .storageModeShared)
      } else {
        device.makeBuffer(length: length, options: .storageModeShared)
      }
    guard let buffer else {
      throw MetalKitError.gpu("Failed to allocate a \(length)-byte staging buffer.")
    }
    return buffer
  }
}

struct ScreenshotResult: Encodable {
  let width: Int
  let height: Int
  let base64: String?
  let uri: String?
}

/// Pixels -> CGImage -> PNG/JPEG/... for screenshots, texture export and the 2D canvas.
enum ImageExport {
  /// CoreGraphics' description of a pixel format, or nil when it cannot draw it.
  static func bitmap(_ format: MTLPixelFormat) -> (bitsPerComponent: Int, info: UInt32)? {
    switch format {
    case .bgra8Unorm, .bgra8Unorm_srgb:
      return (8, CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
    case .rgba8Unorm, .rgba8Unorm_srgb:
      return (8, CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
    case .rgba16Float:
      return (
        16,
        CGBitmapInfo.byteOrder16Little.rawValue | CGBitmapInfo.floatComponents.rawValue
          | CGImageAlphaInfo.premultipliedLast.rawValue
      )
    default: return nil
    }
  }

  static func image(_ pixels: Data, width: Int, height: Int, bytesPerRow: Int, format: MTLPixelFormat) -> CGImage? {
    guard let (bits, info) = bitmap(format), let provider = CGDataProvider(data: pixels as CFData),
      let colorSpace = CGColorSpace(name: format == .rgba16Float ? CGColorSpace.extendedSRGB : CGColorSpace.sRGB)
    else { return nil }
    return CGImage(
      width: width, height: height, bitsPerComponent: bits, bitsPerPixel: bits * 4, bytesPerRow: bytesPerRow,
      space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil,
      shouldInterpolate: true, intent: .defaultIntent)
  }

  static func image(_ texture: MTLTexture) throws -> CGImage {
    guard bitmap(texture.pixelFormat) != nil else {
      throw MetalKitError.unsupported(
        "Only 8-bit RGBA/BGRA and RGBA16Float textures can be turned into images, not "
          + "\(MetalParsing.pixelFormatName(texture.pixelFormat)).")
    }
    let options = TextureTransferOptionsRecord()
    var region = TextureRegionRecord()
    region.depth = 1
    let layout = try TextureTransfer.layout(texture, region: region, options: options)
    var pixels = Data(count: layout.byteCount)
    try pixels.withUnsafeMutableBytes {
      try TextureTransfer.read(texture, into: $0.baseAddress!, layout: layout, options: options)
    }
    guard
      let image = image(
        pixels, width: texture.width, height: texture.height, bytesPerRow: layout.bytesPerRow, format: texture.pixelFormat)
    else {
      throw MetalKitError.gpu("Failed to create an image from the texture.")
    }
    return image
  }

  static func encode(_ image: CGImage, as type: UTType, quality: Double? = nil) throws -> Data {
    let output = NSMutableData()
    let known = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
    guard known.contains(type.identifier),
      let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)
    else {
      throw MetalKitError.unsupported("This system cannot write \(type.preferredFilenameExtension ?? type.identifier) images.")
    }
    let properties = quality.map { [kCGImageDestinationLossyCompressionQuality: $0] as CFDictionary }
    CGImageDestinationAddImage(destination, image, properties)
    guard CGImageDestinationFinalize(destination) else {
      throw MetalKitError.gpu("Encoding the image failed.")
    }
    return output as Data
  }

  static func export(texture: MTLTexture, result: String) throws -> ScreenshotResult {
    return try deliver(png: encode(try image(texture), as: .png), width: texture.width, height: texture.height, result: result)
  }

  static func deliver(png: Data, width: Int, height: Int, result: String) throws -> ScreenshotResult {
    switch result {
    case "base64":
      return ScreenshotResult(width: width, height: height, base64: png.base64EncodedString(), uri: nil)
    case "file":
      let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("munim-metalkit-\(UUID().uuidString).png")
      do {
        try png.write(to: url)
      } catch {
        throw MetalKitError.gpu("Failed to write the image: \(error.localizedDescription)")
      }
      return ScreenshotResult(width: width, height: height, base64: nil, uri: url.absoluteString)
    default:
      throw MetalKitError.invalidArgument("result must be 'base64' or 'file'.")
    }
  }
}
