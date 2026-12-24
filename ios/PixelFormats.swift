import Foundation
import Metal

/// Every pixel format the package knows, by the name used in JavaScript.
///
/// The three-component formats of the iOS 27 SDK (RGB8Unorm, RGB32Float, ...) are left out on
/// purpose: Metal aborts the process on GPUs that lack them and has no way to ask first.
struct PixelFormatInfo {
  let name: String
  let format: MTLPixelFormat
  /// Bytes per pixel, or per block for compressed formats. 0 when it has no single packed layout.
  let blockBytes: Int
  let blockWidth: Int
  let blockHeight: Int

  var isCompressed: Bool { blockWidth > 1 || blockHeight > 1 }
}

enum PixelFormats {
  private static func plain(_ bytes: Int, _ formats: [(String, UInt)]) -> [PixelFormatInfo] {
    return formats.compactMap { name, raw in
      guard let format = MTLPixelFormat(rawValue: raw) else { return nil }
      return PixelFormatInfo(
        name: name, format: format, blockBytes: bytes, blockWidth: 1, blockHeight: 1)
    }
  }

  private static func blocks(_ bytes: Int, _ width: Int, _ height: Int, _ formats: [(String, UInt)]) -> [PixelFormatInfo] {
    return formats.compactMap { name, raw in
      guard let format = MTLPixelFormat(rawValue: raw) else { return nil }
      return PixelFormatInfo(
        name: name, format: format, blockBytes: bytes, blockWidth: width, blockHeight: height)
    }
  }

  static let all: [PixelFormatInfo] = {
    var list = plain(1, [("A8Unorm", 1), ("R8Unorm", 10), ("R8Unorm_sRGB", 11), ("R8Snorm", 12), ("R8Uint", 13), ("R8Sint", 14)])
    list += plain(2, [
      ("R16Unorm", 20), ("R16Snorm", 22), ("R16Uint", 23), ("R16Sint", 24), ("R16Float", 25),
      ("RG8Unorm", 30), ("RG8Unorm_sRGB", 31), ("RG8Snorm", 32), ("RG8Uint", 33), ("RG8Sint", 34),
      ("B5G6R5Unorm", 40), ("A1BGR5Unorm", 41), ("ABGR4Unorm", 42), ("BGR5A1Unorm", 43),
    ])
    list += plain(4, [
      ("R32Uint", 53), ("R32Sint", 54), ("R32Float", 55),
      ("RG16Unorm", 60), ("RG16Snorm", 62), ("RG16Uint", 63), ("RG16Sint", 64), ("RG16Float", 65),
      ("RGBA8Unorm", 70), ("RGBA8Unorm_sRGB", 71), ("RGBA8Snorm", 72), ("RGBA8Uint", 73), ("RGBA8Sint", 74),
      ("BGRA8Unorm", 80), ("BGRA8Unorm_sRGB", 81),
      ("RGB10A2Unorm", 90), ("RGB10A2Uint", 91), ("RG11B10Float", 92), ("RGB9E5Float", 93), ("BGR10A2Unorm", 94),
      ("BGR10_XR", 554), ("BGR10_XR_sRGB", 555),
    ])
    list += plain(8, [
      ("RG32Uint", 103), ("RG32Sint", 104), ("RG32Float", 105),
      ("RGBA16Unorm", 110), ("RGBA16Snorm", 112), ("RGBA16Uint", 113), ("RGBA16Sint", 114), ("RGBA16Float", 115),
      ("BGRA10_XR", 552), ("BGRA10_XR_sRGB", 553),
    ])
    list += plain(16, [("RGBA32Uint", 123), ("RGBA32Sint", 124), ("RGBA32Float", 125)])
    list += plain(0, [("Depth16Unorm", 250), ("Depth32Float", 252), ("Stencil8", 253), ("Depth32Float_Stencil8", 260)])
    list += blocks(8, 4, 4, [
      ("BC1_RGBA", 130), ("BC1_RGBA_sRGB", 131), ("BC4_RUnorm", 140), ("BC4_RSnorm", 141),
      ("EAC_R11Unorm", 170), ("EAC_R11Snorm", 172), ("ETC2_RGB8", 180), ("ETC2_RGB8_sRGB", 181),
      ("ETC2_RGB8A1", 182), ("ETC2_RGB8A1_sRGB", 183),
    ])
    list += blocks(16, 4, 4, [
      ("BC2_RGBA", 132), ("BC2_RGBA_sRGB", 133), ("BC3_RGBA", 134), ("BC3_RGBA_sRGB", 135),
      ("BC5_RGUnorm", 142), ("BC5_RGSnorm", 143), ("BC6H_RGBFloat", 150), ("BC6H_RGBUfloat", 151),
      ("BC7_RGBAUnorm", 152), ("BC7_RGBAUnorm_sRGB", 153),
      ("EAC_RG11Unorm", 174), ("EAC_RG11Snorm", 176), ("EAC_RGBA8", 178), ("EAC_RGBA8_sRGB", 179),
    ])
    let astc: [(Int, Int, UInt)] = [
      (4, 4, 0), (5, 4, 1), (5, 5, 2), (6, 5, 3), (6, 6, 4), (8, 5, 6), (8, 6, 7), (8, 8, 8),
      (10, 5, 9), (10, 6, 10), (10, 8, 11), (10, 10, 12), (12, 10, 13), (12, 12, 14),
    ]
    for (width, height, step) in astc {
      list += blocks(16, width, height, [
        ("ASTC_\(width)x\(height)_sRGB", 186 + step), ("ASTC_\(width)x\(height)_LDR", 204 + step),
        ("ASTC_\(width)x\(height)_HDR", 222 + step),
      ])
    }
    return list
  }()

  static let byName: [String: PixelFormatInfo] = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
  static let byFormat: [UInt: PixelFormatInfo] = Dictionary(uniqueKeysWithValues: all.map { ($0.format.rawValue, $0) })

  static func info(_ format: MTLPixelFormat) -> PixelFormatInfo? {
    return byFormat[format.rawValue]
  }
}
