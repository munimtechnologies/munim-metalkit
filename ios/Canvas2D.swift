import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

// MARK: - Records

struct PointRecord: Decodable {
  var x: Double
  var y: Double
  var cg: CGPoint { CGPoint(x: x, y: y) }
}

struct Rect2DRecord: Decodable {
  var x: Double
  var y: Double
  var width: Double
  var height: Double
  var cg: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

struct CircleRecord: Decodable {
  var center: PointRecord
  var radius: Double
}

struct EllipseRecord: Decodable {
  var center: PointRecord
  var radiusX: Double
  var radiusY: Double
}

struct PathRecord: Decodable {
  var points: [PointRecord]
  var closed: Bool?
}

/// Line, brush and fill styles. A `width` (or brush `size`) means "stroke"; otherwise shapes fill.
struct ShapeStyleRecord: Decodable {
  var color: ColorRecord
  var width: Double?
  var size: Double?
  var capStyle: String?
  var joinStyle: String?
  var dashPattern: [Double]?
  var pattern: String?
  var opacity: Double?
  var blendMode: String?

  var strokeWidth: Double? { width ?? size }
}

struct TextStyleRecord: Decodable {
  var fontFamily: String?
  var fontSize: Double?
  var fontWeight: String?
  var fontStyle: String?
  var color: ColorRecord?
  var alignment: String?
  var baseline: String?
}

struct CanvasResult: Encodable {
  let id: String
  let width: Int
  let height: Int
  let pixelFormat: String
  let texture: TextureResult
}

struct LayerResult: Encodable {
  let id: String
  let name: String
  let visible: Bool
  let opacity: Double
  let blendMode: String
  let commands: [String]
}

struct ColorResult: Encodable {
  let red: Double
  let green: Double
  let blue: Double
  let alpha: Double
}

struct TextSizeResult: Encodable {
  let width: Double
  let height: Double
}

// MARK: - Surface

/// A CoreGraphics bitmap context drawing straight into the memory of a Metal texture: what is drawn
/// is immediately visible to shaders, without an upload. The origin is the top-left corner.
final class CanvasSurface {
  let context: CGContext
  let texture: MTLTexture
  let bytesPerRow: Int
  let buffer: MTLBuffer

  init(width: Int, height: Int, format: MTLPixelFormat) throws {
    let device = try MetalContext.shared.requireDevice()
    guard format != .rgba16Float, let (bits, info) = ImageExport.bitmap(format) else {
      throw MetalKitError.unsupported("A canvas needs an 8-bit RGBA or BGRA pixel format.")
    }
    guard width > 0, height > 0, width <= 16384, height <= 16384 else {
      throw MetalKitError.invalidArgument("Canvas sizes must be between 1 and 16384.")
    }
    let alignment = max(16, device.minimumLinearTextureAlignment(for: format))
    bytesPerRow = (width * 4 + alignment - 1) / alignment * alignment
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: format, width: width, height: height, mipmapped: false)
    descriptor.usage = [.shaderRead, .renderTarget]
    descriptor.storageMode = .shared
    guard let buffer = device.makeBuffer(length: bytesPerRow * height, options: .storageModeShared),
      let texture = buffer.makeTexture(descriptor: descriptor, offset: 0, bytesPerRow: bytesPerRow),
      let context = CGContext(
        data: buffer.contents(), width: width, height: height, bitsPerComponent: bits, bytesPerRow: bytesPerRow,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)
    else {
      throw MetalKitError.gpu("Failed to allocate a \(width)x\(height) canvas.")
    }
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    self.buffer = buffer
    self.texture = texture
    self.context = context
  }

  func clear() {
    context.clear(CGRect(x: 0, y: 0, width: context.width, height: context.height))
  }

  /// Draws an image upright although the context's y axis points down.
  static func draw(_ image: CGImage, in rect: CGRect, on context: CGContext) {
    context.saveGState()
    context.translateBy(x: rect.minX, y: rect.maxY)
    context.scaleBy(x: 1, y: -1)
    context.draw(image, in: CGRect(origin: .zero, size: rect.size))
    context.restoreGState()
  }
}

// MARK: - Canvas

/// The 2D canvas. Only used on `ExtendedAPI.orderedQueue`, so drawing happens in call order.
final class Canvas2D: @unchecked Sendable {
  final class Layer {
    let id = UUID().uuidString
    let name: String
    var visible = true
    var opacity = 1.0
    var blendMode = "normal"
    var surface: CanvasSurface

    init(name: String, surface: CanvasSurface) {
      self.name = name
      self.surface = surface
    }

    var isPlain: Bool { visible && opacity == 1 && blendMode == "normal" }

    var result: LayerResult {
      return LayerResult(id: id, name: name, visible: visible, opacity: opacity, blendMode: blendMode, commands: [])
    }
  }

  private struct State {
    var transform = CGAffineTransform.identity
    var stroke: ShapeStyleRecord?
    var fill: ShapeStyleRecord?
    var text: TextStyleRecord?
  }

  let format: MTLPixelFormat
  private(set) var width: Int
  private(set) var height: Int
  /// What the texture shows. A single plain layer draws into it directly.
  private(set) var output: CanvasSurface
  private(set) var layers: [Layer]
  private var active: Layer
  private var state = State()
  private var stack: [State] = []
  /// Id of `output.texture` in the texture registry.
  var textureId = ""

  init(width: Int, height: Int, format: MTLPixelFormat) throws {
    self.width = width
    self.height = height
    self.format = format
    output = try CanvasSurface(width: width, height: height, format: format)
    active = Layer(name: "Background", surface: output)
    layers = [active]
  }

  private var isDirect: Bool { layers.count == 1 && layers[0].surface === output }
  private var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

  // MARK: Layers

  /// Gives the base layer its own memory once the output is no longer a copy of it.
  private func separate() throws {
    guard isDirect else { return }
    let surface = try CanvasSurface(width: width, height: height, format: format)
    surface.buffer.contents().copyMemory(from: output.buffer.contents(), byteCount: output.buffer.length)
    layers[0].surface = surface
  }

  private func refresh() {
    guard !isDirect else { return }
    output.clear()
    for layer in layers where layer.visible && layer.opacity > 0 {
      guard let image = layer.surface.context.makeImage() else { continue }
      output.context.saveGState()
      output.context.setAlpha(layer.opacity)
      output.context.setBlendMode((try? Self.blendMode(layer.blendMode)) ?? .normal)
      CanvasSurface.draw(image, in: bounds, on: output.context)
      output.context.restoreGState()
    }
  }

  private func layer(_ id: String) throws -> Layer {
    guard let layer = layers.first(where: { $0.id == id }) else {
      throw MetalKitError.notFound(kind: "canvas layer", id: id)
    }
    return layer
  }

  func addLayer(name: String) throws -> Layer {
    try separate()
    let layer = Layer(name: name, surface: try CanvasSurface(width: width, height: height, format: format))
    layers.append(layer)
    refresh()
    return layer
  }

  func removeLayer(_ id: String) throws {
    let target = try layer(id)
    guard layers.count > 1 else {
      throw MetalKitError.invalidArgument("A canvas keeps at least one layer.")
    }
    layers.removeAll { $0 === target }
    if active === target { active = layers.last! }
    refresh()
  }

  func activateLayer(_ id: String) throws {
    active = try layer(id)
  }

  func updateLayer(_ id: String, _ change: (Layer) throws -> Void) throws {
    let target = try layer(id)
    try separate()
    try change(target)
    refresh()
  }

  // MARK: Drawing

  /// Runs `body` on the active layer with the current transform.
  func draw(_ body: (CGContext) throws -> Void) throws {
    let context = active.surface.context
    context.saveGState()
    context.concatenate(state.transform)
    defer {
      context.restoreGState()
      refresh()
    }
    try body(context)
  }

  func clear(_ color: ColorRecord?) {
    active.surface.clear()
    if let color {
      active.surface.context.setFillColor(Self.color(color))
      active.surface.context.fill(bounds)
    }
    refresh()
  }

  func shape(_ path: CGPath, style: ShapeStyleRecord?, strokeOnly: Bool = false) throws {
    let fallback = strokeOnly ? state.stroke : (state.fill ?? state.stroke)
    guard let style = style ?? fallback else {
      throw MetalKitError.invalidArgument(
        strokeOnly
          ? "Pass a style, or set one with setLineStyle or setBrushStyle first."
          : "Pass a style, or set one with setFillStyle or setLineStyle first.")
    }
    try draw { context in
      context.setAlpha(style.opacity ?? 1)
      context.setBlendMode(try Self.blendMode(style.blendMode ?? "normal"))
      let color = Self.color(style.color)
      if let width = style.strokeWidth {
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.setLineCap(try Self.cap(style.capStyle ?? (style.size == nil ? "butt" : "round")))
        context.setLineJoin(try Self.join(style.joinStyle ?? (style.size == nil ? "miter" : "round")))
        if let dash = style.dashPattern, !dash.isEmpty {
          guard dash.allSatisfy({ $0 >= 0 }), dash.contains(where: { $0 > 0 }) else {
            throw MetalKitError.invalidArgument("dashPattern needs non-negative lengths.")
          }
          context.setLineDash(phase: 0, lengths: dash.map { CGFloat($0) })
        }
        context.addPath(path)
        context.strokePath()
      } else {
        try Self.fill(path, color: color, pattern: style.pattern, on: context)
      }
    }
  }

  private static func fill(_ path: CGPath, color: CGColor, pattern: String?, on context: CGContext) throws {
    let lines: [Bool]  // horizontal, vertical, diagonal
    switch pattern {
    case nil, "solid":
      context.setFillColor(color)
      context.addPath(path)
      context.fillPath()
      return
    case "horizontal": lines = [true, false, false]
    case "vertical": lines = [false, true, false]
    case "diagonal": lines = [false, false, true]
    case "crosshatch": lines = [true, true, false]
    case let other?: throw MetalKitError.invalidArgument("Unknown fill pattern '\(other)'.")
    }
    let box = path.boundingBox
    guard !box.isNull, !box.isInfinite else { return }
    context.addPath(path)
    context.clip()
    context.setStrokeColor(color)
    context.setLineWidth(1)
    let spacing = 6.0
    func stroke(from: CGPoint, to: CGPoint) {
      context.move(to: from)
      context.addLine(to: to)
    }
    if lines[0] {
      for y in stride(from: (box.minY / spacing).rounded(.down) * spacing + 0.5, through: box.maxY, by: spacing) {
        stroke(from: CGPoint(x: box.minX, y: y), to: CGPoint(x: box.maxX, y: y))
      }
    }
    if lines[1] {
      for x in stride(from: (box.minX / spacing).rounded(.down) * spacing + 0.5, through: box.maxX, by: spacing) {
        stroke(from: CGPoint(x: x, y: box.minY), to: CGPoint(x: x, y: box.maxY))
      }
    }
    if lines[2] {
      for x in stride(from: box.minX - box.height, through: box.maxX, by: spacing) {
        stroke(from: CGPoint(x: x, y: box.maxY), to: CGPoint(x: x + box.height, y: box.minY))
      }
    }
    context.strokePath()
  }

  func drawText(_ text: String, at point: CGPoint, style: TextStyleRecord?) throws {
    let style = style ?? state.text ?? TextStyleRecord()
    let layout = try TextLayout(text, style: style)
    try draw { context in
      let first: Double
      switch style.baseline {
      case nil, "alphabetic": first = 0
      case "top": first = layout.ascent
      case "hanging": first = layout.ascent * 0.8
      case "middle": first = layout.ascent - layout.height / 2
      case "bottom": first = layout.ascent - layout.height
      case let other?: throw MetalKitError.invalidArgument("Unknown text baseline '\(other)'.")
      }
      for (index, line) in layout.lines.enumerated() {
        let offset: Double
        switch style.alignment {
        case nil, "left": offset = 0
        case "center": offset = -line.width / 2
        case "right": offset = -line.width
        case let other?: throw MetalKitError.invalidArgument("Unknown text alignment '\(other)'.")
        }
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: point.x + offset, y: point.y + first + Double(index) * layout.lineHeight)
        CTLineDraw(line.line, context)
      }
    }
  }

  func drawImage(_ image: CGImage, in rect: CGRect) throws {
    try draw { CanvasSurface.draw(image, in: rect, on: $0) }
  }

  func composite(_ source: Canvas2D, operation: String) throws {
    let mode = try Self.blendMode(operation)
    guard let image = source.output.context.makeImage() else {
      throw MetalKitError.gpu("Failed to read the source canvas.")
    }
    try draw { context in
      context.setBlendMode(mode)
      CanvasSurface.draw(image, in: CGRect(x: 0, y: 0, width: source.width, height: source.height), on: context)
    }
  }

  // MARK: State

  func save() { stack.append(state) }

  func restore() throws {
    guard let last = stack.popLast() else {
      throw MetalKitError.invalidArgument("restoreCanvas2D without a matching saveCanvas2D.")
    }
    state = last
  }

  func transform(_ change: (CGAffineTransform) -> CGAffineTransform) { state.transform = change(state.transform) }
  func setStroke(_ style: ShapeStyleRecord) { state.stroke = style }
  func setFill(_ style: ShapeStyleRecord) { state.fill = style }
  func setText(_ style: TextStyleRecord) { state.text = style }

  // MARK: Whole-canvas operations

  /// Replaces every layer's memory with a new size and redraws the old pixels through `body`.
  private func rebuild(width: Int, height: Int, _ body: (CGImage, CGContext) -> Void) throws {
    let direct = isDirect
    let surfaces = try layers.map { layer -> CanvasSurface in
      let surface = try CanvasSurface(width: width, height: height, format: format)
      if let image = layer.surface.context.makeImage() {
        surface.context.saveGState()
        body(image, surface.context)
        surface.context.restoreGState()
      }
      return surface
    }
    let newOutput = direct ? surfaces[0] : try CanvasSurface(width: width, height: height, format: format)
    for (layer, surface) in zip(layers, surfaces) { layer.surface = surface }
    output = newOutput
    self.width = width
    self.height = height
    refresh()
  }

  func resize(width: Int, height: Int) throws {
    try rebuild(width: width, height: height) { image, context in
      context.interpolationQuality = .high
      CanvasSurface.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height), on: context)
    }
  }

  func crop(_ rect: CGRect) throws {
    let area = rect.integral
    guard bounds.contains(area), !area.isEmpty else {
      throw MetalKitError.invalidArgument("The crop rectangle is outside the \(width)x\(height) canvas.")
    }
    let full = bounds
    try rebuild(width: Int(area.width), height: Int(area.height)) { image, context in
      CanvasSurface.draw(image, in: full.offsetBy(dx: -area.minX, dy: -area.minY), on: context)
    }
  }

  func flip(horizontal: Bool, vertical: Bool) throws {
    let full = bounds
    try rebuild(width: width, height: height) { image, context in
      context.translateBy(x: horizontal ? full.width : 0, y: vertical ? full.height : 0)
      context.scaleBy(x: horizontal ? -1 : 1, y: vertical ? -1 : 1)
      CanvasSurface.draw(image, in: full, on: context)
    }
  }

  // MARK: Pixels

  private var isBGRA: Bool { format == .bgra8Unorm || format == .bgra8Unorm_srgb }

  private func pixel(_ surface: CanvasSurface, _ x: Int, _ y: Int) throws -> UnsafeMutablePointer<UInt8> {
    guard x >= 0, y >= 0, x < width, y < height else {
      throw MetalKitError.invalidArgument("Pixel (\(x), \(y)) is outside the \(width)x\(height) canvas.")
    }
    return surface.buffer.contents().advanced(by: y * surface.bytesPerRow + x * 4).assumingMemoryBound(to: UInt8.self)
  }

  func readPixel(_ x: Int, _ y: Int) throws -> ColorResult {
    let bytes = try pixel(output, x, y)
    let alpha = Double(bytes[3]) / 255
    // Stored premultiplied; callers get straight color.
    func channel(_ index: Int) -> Double { alpha > 0 ? min(1, Double(bytes[index]) / 255 / alpha) : 0 }
    return ColorResult(red: channel(isBGRA ? 2 : 0), green: channel(1), blue: channel(isBGRA ? 0 : 2), alpha: alpha)
  }

  func writePixel(_ x: Int, _ y: Int, _ color: ColorRecord) throws {
    let bytes = try pixel(active.surface, x, y)
    let alpha = min(max(color.alpha ?? 1, 0), 1)
    func byte(_ value: Double?) -> UInt8 { UInt8((min(max(value ?? 0, 0), 1) * alpha * 255).rounded()) }
    bytes[isBGRA ? 2 : 0] = byte(color.red)
    bytes[1] = byte(color.green)
    bytes[isBGRA ? 0 : 2] = byte(color.blue)
    bytes[3] = UInt8((alpha * 255).rounded())
    refresh()
  }

  func readData() -> Data {
    var data = Data(capacity: width * height * 4)
    for y in 0..<height {
      data.append(
        output.buffer.contents().advanced(by: y * output.bytesPerRow).assumingMemoryBound(to: UInt8.self), count: width * 4)
    }
    return data
  }

  func writeData(_ data: Data) throws {
    guard data.count == width * height * 4 else {
      throw MetalKitError.invalidArgument("setCanvas2DData needs \(width * height * 4) bytes, got \(data.count).")
    }
    let surface = active.surface
    data.withUnsafeBytes { raw in
      for y in 0..<height {
        surface.buffer.contents().advanced(by: y * surface.bytesPerRow)
          .copyMemory(from: raw.baseAddress!.advanced(by: y * width * 4), byteCount: width * 4)
      }
    }
    refresh()
  }

  func export(_ name: String) throws -> Data {
    let type: UTType
    switch name {
    case "png": type = .png
    case "jpg", "jpeg": type = .jpeg
    case "webp": type = .webP
    case "heic": type = .heic
    default: throw MetalKitError.invalidArgument("Unknown image format '\(name)'.")
    }
    guard let image = output.context.makeImage() else { throw MetalKitError.gpu("Failed to read the canvas.") }
    return try ImageExport.encode(image, as: type, quality: type == .png ? nil : 0.92)
  }

  // MARK: Parsing

  static func color(_ color: ColorRecord) -> CGColor {
    return CGColor(
      colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
      components: [color.red ?? 0, color.green ?? 0, color.blue ?? 0, color.alpha ?? 1].map { CGFloat($0) })!
  }

  private static func cap(_ name: String) throws -> CGLineCap {
    switch name {
    case "butt": return .butt
    case "round": return .round
    case "square": return .square
    default: throw MetalKitError.invalidArgument("Unknown capStyle '\(name)'.")
    }
  }

  private static func join(_ name: String) throws -> CGLineJoin {
    switch name {
    case "miter": return .miter
    case "round": return .round
    case "bevel": return .bevel
    default: throw MetalKitError.invalidArgument("Unknown joinStyle '\(name)'.")
    }
  }

  static func blendMode(_ name: String) throws -> CGBlendMode {
    switch name {
    case "normal", "source-over", "sourceOver": return .normal
    case "multiply": return .multiply
    case "screen": return .screen
    case "overlay": return .overlay
    case "softLight", "soft-light": return .softLight
    case "hardLight", "hard-light": return .hardLight
    case "colorDodge", "color-dodge": return .colorDodge
    case "colorBurn", "color-burn": return .colorBurn
    case "darken": return .darken
    case "lighten": return .lighten
    case "difference": return .difference
    case "exclusion": return .exclusion
    case "copy": return .copy
    case "source-in": return .sourceIn
    case "source-out": return .sourceOut
    case "source-atop": return .sourceAtop
    case "destination-over": return .destinationOver
    case "destination-in": return .destinationIn
    case "destination-out", "erase": return .destinationOut
    case "destination-atop": return .destinationAtop
    case "xor": return .xor
    case "lighter", "add": return .plusLighter
    default: throw MetalKitError.invalidArgument("Unknown blend mode '\(name)'.")
    }
  }
}

// MARK: - Text

struct TextLayout {
  let lines: [(line: CTLine, width: Double)]
  let ascent: Double
  let lineHeight: Double

  var width: Double { lines.map(\.width).max() ?? 0 }
  var height: Double { Double(lines.count) * lineHeight }

  init(_ text: String, style: TextStyleRecord) throws {
    let font = try TextLayout.font(style)
    ascent = CTFontGetAscent(font)
    lineHeight = ascent + CTFontGetDescent(font) + CTFontGetLeading(font)
    let color = Canvas2D.color(style.color ?? ColorRecord(red: 0, green: 0, blue: 0, alpha: 1))
    let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
    lines = text.components(separatedBy: "\n").map { part in
      let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, part as CFString, attributes)!)
      return (line, CTLineGetTypographicBounds(line, nil, nil, nil))
    }
  }

  private static func font(_ style: TextStyleRecord) throws -> CTFont {
    let size = style.fontSize ?? 16
    guard size > 0, size <= 4096 else { throw MetalKitError.invalidArgument("fontSize must be between 0 and 4096.") }
    let weights: [String: Double] = [
      "100": -0.8, "200": -0.6, "300": -0.4, "400": 0, "normal": 0, "500": 0.23, "600": 0.3, "700": 0.4, "bold": 0.4,
      "800": 0.56, "900": 0.62,
    ]
    guard let weight = weights[style.fontWeight ?? "normal"] else {
      throw MetalKitError.invalidArgument("Unknown fontWeight '\(style.fontWeight ?? "")'.")
    }
    var traits: [CFString: Any] = [kCTFontWeightTrait: weight]
    switch style.fontStyle {
    case nil, "normal": break
    case "italic", "oblique": traits[kCTFontSymbolicTrait] = CTFontSymbolicTraits.traitItalic.rawValue
    case let other?: throw MetalKitError.invalidArgument("Unknown fontStyle '\(other)'.")
    }
    let family = style.fontFamily ?? "System"
    let base: CTFontDescriptor
    if ["System", "system", "system-ui", ""].contains(family),
      let system = CTFontCreateUIFontForLanguage(.system, size, nil)
    {
      base = CTFontCopyFontDescriptor(system)
    } else {
      base = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
    }
    let descriptor = CTFontDescriptorCreateCopyWithAttributes(base, [kCTFontTraitsAttribute: traits] as CFDictionary)
    return CTFontCreateWithFontDescriptor(descriptor, size, nil)
  }
}

// MARK: - Handlers

extension ExtendedAPI {
  private static func canvas(_ args: InvokeArgs) throws -> Canvas2D {
    return try MetalStore.shared.canvases.get(try args.next(String.self))
  }

  private static func onCanvas(_ body: @escaping (Canvas2D, InvokeArgs) throws -> Void) -> Handler {
    return .ordered { args in
      try body(try canvas(args), args)
      return NoResult()
    }
  }

  /// The texture object changes when a canvas is resized, but keeps its id.
  private static func updateTexture(_ canvas: Canvas2D, _ args: InvokeArgs) {
    MetalStore.shared.textures.set(canvas.output.texture, id: canvas.textureId, owner: args.owner)
  }

  static let canvasHandlers: [String: Handler] = [
    "createCanvas2D": .ordered { args in
      let (width, height) = (try args.next(Int.self), try args.next(Int.self))
      let format = try MetalParsing.pixelFormat(try args.optional(String.self) ?? "BGRA8Unorm")
      let canvas = try Canvas2D(width: width, height: height, format: format)
      canvas.textureId = MetalStore.shared.textures.insert(canvas.output.texture, owner: args.owner)
      return CanvasResult(
        id: MetalStore.shared.canvases.insert(canvas, owner: args.owner), width: width, height: height,
        pixelFormat: MetalParsing.pixelFormatName(format),
        texture: TextureResult(canvas.output.texture, id: canvas.textureId))
    },
    "releaseCanvas2D": .ordered { args in
      let id = try args.next(String.self)
      if let canvas = MetalStore.shared.canvases.find(id) { MetalStore.shared.textures.remove(canvas.textureId) }
      MetalStore.shared.canvases.remove(id)
      return NoResult()
    },
    "clearCanvas2D": onCanvas { canvas, args in canvas.clear(try args.optional()) },
    "drawLine2D": onCanvas { canvas, args in
      let path = CGMutablePath()
      path.move(to: try args.next(PointRecord.self).cg)
      path.addLine(to: try args.next(PointRecord.self).cg)
      try canvas.shape(path, style: try args.optional(), strokeOnly: true)
    },
    "drawRectangle2D": onCanvas { canvas, args in
      try canvas.shape(CGPath(rect: try args.next(Rect2DRecord.self).cg, transform: nil), style: try args.optional())
    },
    "drawCircle2D": onCanvas { canvas, args in
      let circle = try args.next(CircleRecord.self)
      guard circle.radius >= 0 else { throw MetalKitError.invalidArgument("radius must not be negative.") }
      let box = CGRect(
        x: circle.center.x - circle.radius, y: circle.center.y - circle.radius, width: circle.radius * 2,
        height: circle.radius * 2)
      try canvas.shape(CGPath(ellipseIn: box, transform: nil), style: try args.optional())
    },
    "drawEllipse2D": onCanvas { canvas, args in
      let ellipse = try args.next(EllipseRecord.self)
      guard ellipse.radiusX >= 0, ellipse.radiusY >= 0 else {
        throw MetalKitError.invalidArgument("Radii must not be negative.")
      }
      let box = CGRect(
        x: ellipse.center.x - ellipse.radiusX, y: ellipse.center.y - ellipse.radiusY, width: ellipse.radiusX * 2,
        height: ellipse.radiusY * 2)
      try canvas.shape(CGPath(ellipseIn: box, transform: nil), style: try args.optional())
    },
    "drawPath2D": onCanvas { canvas, args in
      let record = try args.next(PathRecord.self)
      guard record.points.count >= 2 else { throw MetalKitError.invalidArgument("A path needs at least two points.") }
      let path = CGMutablePath()
      path.addLines(between: record.points.map(\.cg))
      if record.closed == true { path.closeSubpath() }
      try canvas.shape(path, style: try args.optional(), strokeOnly: true)
    },
    "drawText2D": onCanvas { canvas, args in
      let text = try args.next(String.self)
      try canvas.drawText(text, at: try args.next(PointRecord.self).cg, style: try args.optional())
    },
    "measureText2D": .ordered { args in
      let text = try args.next(String.self)
      let layout = try TextLayout(text, style: try args.optional() ?? TextStyleRecord())
      return TextSizeResult(width: layout.width, height: layout.height)
    },
    "drawImage2D": onCanvas { canvas, args in
      let texture = try MetalStore.shared.textures.get(try args.next(String.self))
      let destination = try args.next(Rect2DRecord.self).cg
      var image = try ImageExport.image(texture)
      if let source = try args.optional(Rect2DRecord.self)?.cg {
        guard let part = image.cropping(to: source) else {
          throw MetalKitError.invalidArgument("The source rectangle is outside the texture.")
        }
        image = part
      }
      try canvas.drawImage(image, in: destination)
    },
    "compositeCanvas2D": onCanvas { canvas, args in
      let source = try MetalStore.shared.canvases.get(try args.next(String.self))
      try canvas.composite(source, operation: try args.optional() ?? "normal")
    },
    "saveCanvas2D": onCanvas { canvas, _ in canvas.save() },
    "restoreCanvas2D": onCanvas { canvas, _ in try canvas.restore() },
    "translateCanvas2D": onCanvas { canvas, args in
      let (x, y) = (try args.next(Double.self), try args.next(Double.self))
      canvas.transform { $0.translatedBy(x: x, y: y) }
    },
    "rotateCanvas2D": onCanvas { canvas, args in
      let angle = try args.next(Double.self)
      canvas.transform { $0.rotated(by: angle) }
    },
    "scaleCanvas2D": onCanvas { canvas, args in
      let (x, y) = (try args.next(Double.self), try args.next(Double.self))
      canvas.transform { $0.scaledBy(x: x, y: y) }
    },
    "setTransformCanvas2D": onCanvas { canvas, args in
      let m = try args.next([Double].self)
      guard m.count == 6 else { throw MetalKitError.invalidArgument("The matrix needs 6 numbers: [a, b, c, d, tx, ty].") }
      canvas.transform { _ in CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5]) }
    },
    "createDrawingLayer": .ordered { args in
      let canvas = try canvas(args)
      return try canvas.addLayer(name: try args.next(String.self)).result
    },
    "getDrawingLayers": .ordered { args in try canvas(args).layers.map(\.result) },
    "deleteDrawingLayer": onCanvas { canvas, args in try canvas.removeLayer(try args.next()) },
    "setActiveLayer": onCanvas { canvas, args in try canvas.activateLayer(try args.next()) },
    "setLayerOpacity": onCanvas { canvas, args in
      let id = try args.next(String.self)
      let opacity = try args.next(Double.self)
      guard (0...1).contains(opacity) else { throw MetalKitError.invalidArgument("opacity must be between 0 and 1.") }
      try canvas.updateLayer(id) { $0.opacity = opacity }
    },
    "setLayerBlendMode": onCanvas { canvas, args in
      let id = try args.next(String.self)
      let mode = try args.next(String.self)
      _ = try Canvas2D.blendMode(mode)
      try canvas.updateLayer(id) { $0.blendMode = mode }
    },
    "toggleLayerVisibility": onCanvas { canvas, args in
      try canvas.updateLayer(try args.next()) { $0.visible.toggle() }
    },
    "setBrushStyle": onCanvas { canvas, args in
      let style = try args.next(ShapeStyleRecord.self)
      guard style.strokeWidth != nil else { throw MetalKitError.invalidArgument("A brush style needs a size.") }
      canvas.setStroke(style)
    },
    "setLineStyle": onCanvas { canvas, args in
      let style = try args.next(ShapeStyleRecord.self)
      guard style.strokeWidth != nil else { throw MetalKitError.invalidArgument("A line style needs a width.") }
      canvas.setStroke(style)
    },
    "setFillStyle": onCanvas { canvas, args in canvas.setFill(try args.next()) },
    "setTextStyle": onCanvas { canvas, args in canvas.setText(try args.next()) },
    "resizeCanvas2D": onCanvas { canvas, args in
      try canvas.resize(width: try args.next(), height: try args.next())
      updateTexture(canvas, args)
    },
    "cropCanvas2D": onCanvas { canvas, args in
      try canvas.crop(try args.next(Rect2DRecord.self).cg)
      updateTexture(canvas, args)
    },
    "flipCanvas2D": onCanvas { canvas, args in
      try canvas.flip(horizontal: try args.next(), vertical: try args.next())
      updateTexture(canvas, args)
    },
    "importImageToCanvas2D": onCanvas { canvas, args in
      let data = try args.next(BinaryArg.self).data
      guard let source = CGImageSourceCreateWithData(data as CFData, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
      else {
        throw MetalKitError.invalidArgument("The data is not an image.")
      }
      let origin = try args.optional(PointRecord.self)?.cg ?? .zero
      try canvas.drawImage(image, in: CGRect(origin: origin, size: CGSize(width: image.width, height: image.height)))
    },
    "getCanvas2DPixel": .ordered { args in
      let canvas = try canvas(args)
      return try canvas.readPixel(try args.next(), try args.next())
    },
    "setCanvas2DPixel": onCanvas { canvas, args in
      try canvas.writePixel(try args.next(), try args.next(), try args.next())
    },
    "setCanvas2DData": onCanvas { canvas, args in try canvas.writeData(try args.next(BinaryArg.self).data) },
  ]

  static let canvasBytesHandlers: [String: BytesHandler] = [
    "exportCanvas2D": .ordered { args in
      let canvas = try canvas(args)
      return try canvas.export(try args.optional() ?? "png")
    },
    "getCanvas2DData": .ordered { args in try canvas(args).readData() },
  ]
}
