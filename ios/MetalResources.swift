import Foundation
import Metal
import NitroModules
import QuartzCore

// MARK: - Shared device

/// Process-wide Metal device and command queue.
/// `MTLDevice` and `MTLCommandQueue` are documented as thread-safe, so sharing them across
/// the module's async functions and the view's main-thread rendering is safe.
final class MetalContext: @unchecked Sendable {
  static let shared = MetalContext()

  let device: MTLDevice?
  let commandQueue: MTLCommandQueue?

  private init() {
    let device = MTLCreateSystemDefaultDevice()
    self.device = device
    self.commandQueue = device?.makeCommandQueue()
  }

  func requireDevice() throws -> MTLDevice {
    guard let device else {
      throw MetalKitError.deviceNotAvailable()
    }
    return device
  }

  func requireQueue() throws -> MTLCommandQueue {
    guard let commandQueue else {
      throw MetalKitError.deviceNotAvailable()
    }
    return commandQueue
  }
}

// MARK: - Locked registry

/// Thread-safe id -> resource map. Async functions run concurrently on background queues,
/// so every registry access goes through a lock.
///
/// The registries are process-wide (see `MetalStore`) so that a `MunimMetalkitView` can bind
/// buffers, textures and pipelines by the ids JavaScript got from the module. Every entry records
/// the module instance that created it, so a module that is torn down (e.g. on a JavaScript
/// reload) only releases its own resources.
final class ResourceRegistry<Value>: @unchecked Sendable {
  private struct Entry {
    let value: Value
    let owner: ObjectIdentifier
  }

  private var items: [String: Entry] = [:]
  private let lock = NSLock()
  let kind: String

  init(kind: String) {
    self.kind = kind
  }

  func insert(_ value: Value, owner: ObjectIdentifier) -> String {
    let id = UUID().uuidString
    lock.withLock { items[id] = Entry(value: value, owner: owner) }
    return id
  }

  /// Stores a value under an id chosen by the caller (side tables keyed by another registry's id).
  func set(_ value: Value, id: String, owner: ObjectIdentifier) {
    lock.withLock { items[id] = Entry(value: value, owner: owner) }
  }

  func find(_ id: String) -> Value? {
    return lock.withLock { items[id]?.value }
  }

  func get(_ id: String) throws -> Value {
    guard let value = lock.withLock({ items[id]?.value }) else {
      throw MetalKitError.notFound(kind: kind, id: id)
    }
    return value
  }

  @discardableResult
  func remove(_ id: String) -> Bool {
    return lock.withLock { items.removeValue(forKey: id) != nil }
  }

  var values: [Value] {
    return lock.withLock { items.values.map(\.value) }
  }

  func count(owner: ObjectIdentifier) -> Int {
    return lock.withLock { items.values.reduce(0) { $0 + ($1.owner == owner ? 1 : 0) } }
  }

  func removeAll(owner: ObjectIdentifier) {
    lock.withLock { items = items.filter { $0.value.owner != owner } }
  }
}

/// A render pipeline plus the attachment layout it was built for, so a view can check that the
/// pipeline matches its render target before drawing with it (a mismatch is a Metal validation
/// error, not a recoverable one).
struct RenderPipelineEntry {
  let state: MTLRenderPipelineState
  /// One entry per color attachment (`.invalid` for a gap).
  let colorPixelFormats: [MTLPixelFormat]
  let depthPixelFormat: MTLPixelFormat
  let stencilPixelFormat: MTLPixelFormat
  let sampleCount: Int
  /// Built from object/mesh functions: drawn with `meshThreadgroups`, not with vertices.
  let isMesh: Bool
  let supportsIndirectCommandBuffers: Bool

  var colorPixelFormat: MTLPixelFormat { colorPixelFormats.first ?? .invalid }
}

/// Process-wide resource registries shared by the module and the views.
final class MetalStore: @unchecked Sendable {
  static let shared = MetalStore()

  let textures = ResourceRegistry<MTLTexture>(kind: "texture")
  let buffers = ResourceRegistry<MTLBuffer>(kind: "buffer")
  let libraries = ResourceRegistry<MTLLibrary>(kind: "shader library")
  let computePipelines = ResourceRegistry<MTLComputePipelineState>(kind: "compute pipeline")
  let renderPipelines = ResourceRegistry<RenderPipelineEntry>(kind: "render pipeline")

  let samplers = ResourceRegistry<MTLSamplerState>(kind: "sampler")
  let depthStencilStates = ResourceRegistry<MTLDepthStencilState>(kind: "depth-stencil state")
  let heaps = ResourceRegistry<MTLHeap>(kind: "heap")
  let events = ResourceRegistry<MTLSharedEvent>(kind: "shared event")
  let archives = ResourceRegistry<MTLBinaryArchive>(kind: "binary archive")
  let accelerationStructures = ResourceRegistry<AccelerationStructureEntry>(kind: "acceleration structure")
  let indirectCommandBuffers = ResourceRegistry<IndirectCommandBufferEntry>(kind: "indirect command buffer")
  /// Resources an argument buffer points to, keyed by the buffer's id.
  let argumentBuffers = ResourceRegistry<ArgumentBufferEntry>(kind: "argument buffer")
  let effects = ResourceRegistry<MetalFXEffect>(kind: "MetalFX effect")
  /// `MTLTensor` values. Untyped because the type only exists in the iOS 26 SDK.
  let tensors = ResourceRegistry<AnyObject>(kind: "tensor")
  /// `MTL4MachineLearningPipelineState` values, untyped for the same reason.
  let machineLearningPipelines = ResourceRegistry<AnyObject>(kind: "machine learning pipeline")
  let meshes = ResourceRegistry<MeshEntry>(kind: "mesh")
  let canvases = ResourceRegistry<Canvas2D>(kind: "canvas")
  let animations = ResourceRegistry<NativeAnimation>(kind: "animation")

  func removeAll(owner: ObjectIdentifier) {
    textures.removeAll(owner: owner)
    buffers.removeAll(owner: owner)
    libraries.removeAll(owner: owner)
    computePipelines.removeAll(owner: owner)
    renderPipelines.removeAll(owner: owner)
    samplers.removeAll(owner: owner)
    depthStencilStates.removeAll(owner: owner)
    heaps.removeAll(owner: owner)
    events.removeAll(owner: owner)
    archives.removeAll(owner: owner)
    accelerationStructures.removeAll(owner: owner)
    indirectCommandBuffers.removeAll(owner: owner)
    argumentBuffers.removeAll(owner: owner)
    effects.removeAll(owner: owner)
    tensors.removeAll(owner: owner)
    machineLearningPipelines.removeAll(owner: owner)
    meshes.removeAll(owner: owner)
    canvases.removeAll(owner: owner)
    animations.removeAll(owner: owner)
  }

  func releaseBuffer(_ id: String) {
    buffers.remove(id)
    argumentBuffers.remove(id)
  }
}

// MARK: - Binding indices shared with shaders

/// Buffer index of the per-frame `MunimFrame` struct in view shaders (vertex, fragment, kernel).
let frameUniformsIndex = 30
/// Buffer index of the view's `uniformBufferId` snapshot.
let uniformsIndex = 29
/// `buffers[i]` is bound at `[[buffer(i)]]`, so at most this many buffers fit below the two above.
let maxViewBuffers = 29
/// Textures bound per stage (`[[texture(0)]]` ... `[[texture(30)]]`).
let maxViewTextures = 31

/// Layout-compatible with the MSL struct documented in the README (`MunimFrame`):
/// `float time; float deltaTime; float2 resolution; uint frameIndex; float renderScale;` (24 bytes).
struct FrameUniforms {
  var time: Float = 0
  var deltaTime: Float = 0
  var resolution = SIMD2<Float>(0, 0)
  var frameIndex: UInt32 = 0
  var renderScale: Float = 1
}

// MARK: - Performance stats

/// Real timing data collected from command buffers (`gpuStartTime`/`gpuEndTime`) and from the
/// view's frame callbacks.
final class PerformanceStats: @unchecked Sendable {
  static let shared = PerformanceStats()

  private let lock = NSLock()
  private var lastComputeGpuTimeMs: Double?
  private var lastFrameGpuTimeMs: Double?
  private var frameIntervalsMs: [Double] = []
  private var lastFrameTimestamp: CFTimeInterval?
  private var framesRendered: Int = 0
  private var lastFrameDrawCalls: Int = 0
  private var lastFrameTriangles: Int = 0

  func recordCompute(gpuTimeMs: Double) {
    lock.withLock { lastComputeGpuTimeMs = gpuTimeMs }
  }

  /// Called on the main thread when the view encodes a frame.
  func recordFrameEncoded(drawCalls: Int, triangles: Int) {
    let now = CACurrentMediaTime()
    lock.withLock {
      if let last = lastFrameTimestamp {
        frameIntervalsMs.append((now - last) * 1000)
        if frameIntervalsMs.count > 60 {
          frameIntervalsMs.removeFirst(frameIntervalsMs.count - 60)
        }
      }
      lastFrameTimestamp = now
      framesRendered += 1
      lastFrameDrawCalls = drawCalls
      lastFrameTriangles = triangles
    }
  }

  func recordFrameGpu(gpuTimeMs: Double) {
    lock.withLock { lastFrameGpuTimeMs = gpuTimeMs }
  }

  func snapshot() -> NativeFrameStats {
    return lock.withLock {
      let average = frameIntervalsMs.isEmpty ? 0 : frameIntervalsMs.reduce(0, +) / Double(frameIntervalsMs.count)
      return NativeFrameStats(
        frameTime: average,
        fps: average > 0 ? 1000 / average : 0,
        gpuFrameTime: lastFrameGpuTimeMs,
        lastComputeGpuTime: lastComputeGpuTimeMs,
        framesRendered: Double(framesRendered),
        drawCallCount: Double(lastFrameDrawCalls),
        triangleCount: Double(lastFrameTriangles))
    }
  }
}

/// GPU execution time of a completed command buffer in milliseconds, or nil if unavailable.
func gpuTimeMs(of commandBuffer: MTLCommandBuffer) -> Double? {
  let start = commandBuffer.gpuStartTime
  let end = commandBuffer.gpuEndTime
  guard start > 0, end >= start else {
    return nil
  }
  return (end - start) * 1000
}

// MARK: - Errors

/// An error with a stable code. Nitro passes `description` to JavaScript as the error message;
/// the TypeScript wrapper turns the `[ERR_...]` prefix back into `error.code`.
struct MetalKitException: Error, CustomStringConvertible, LocalizedError {
  let code: String
  let reason: String

  var description: String {
    return "[\(code)] \(reason)"
  }

  var errorDescription: String? {
    return description
  }
}

enum MetalKitError {
  static func make(_ code: String, _ message: String) -> MetalKitException {
    return MetalKitException(code: code, reason: message)
  }

  /// Keeps coded errors as they are and gives any other error (file system, networking, ...) a code.
  static func wrap(_ error: Error) -> MetalKitException {
    if let error = error as? MetalKitException {
      return error
    }
    return make("ERR_UNEXPECTED", error.localizedDescription)
  }

  static func deviceNotAvailable() -> MetalKitException {
    return make("ERR_METAL_UNAVAILABLE", "Metal is not available on this device.")
  }

  static func notFound(kind: String, id: String) -> MetalKitException {
    return make("ERR_NOT_FOUND", "No \(kind) with id '\(id)'. It may have been released.")
  }

  static func invalidArgument(_ message: String) -> MetalKitException {
    return make("ERR_INVALID_ARGUMENT", message)
  }

  static func unsupported(_ message: String) -> MetalKitException {
    return make("ERR_UNSUPPORTED", message)
  }

  static func gpu(_ message: String) -> MetalKitException {
    return make("ERR_GPU", message)
  }
}

// MARK: - Promise helpers

/// Background queue for the module's async work. Metal objects and the registries are
/// thread-safe, so work runs concurrently (as Expo's async functions did).
let metalWorkQueue = DispatchQueue(label: "munim-metalkit.work", qos: .userInitiated, attributes: .concurrent)

/// Runs `body` synchronously (on the calling, JavaScript, thread) and returns an already settled
/// promise. Used for cheap operations whose input is only valid during the call (a borrowed
/// JavaScript ArrayBuffer), so the bytes are copied once, straight into Metal memory.
func settledNow<T>(_ body: () throws -> T) -> Promise<T> {
  do {
    return Promise.resolved(withResult: try body())
  } catch {
    return Promise.rejected(withError: MetalKitError.wrap(error))
  }
}

/// Runs `body` off the JavaScript thread and settles a Nitro promise with its result.
func runAsync<T>(_ body: @escaping () throws -> T) -> Promise<T> {
  let promise = Promise<T>()
  metalWorkQueue.async {
    do {
      promise.resolve(withResult: try body())
    } catch {
      promise.reject(withError: MetalKitError.wrap(error))
    }
  }
  return promise
}

/// Runs `body` on the main thread (views) and settles a Nitro promise with its result.
func runOnMain<T>(_ body: @escaping @MainActor () throws -> T) -> Promise<T> {
  let promise = Promise<T>()
  DispatchQueue.main.async {
    MainActor.assumeIsolated {
      do {
        promise.resolve(withResult: try body())
      } catch {
        promise.reject(withError: MetalKitError.wrap(error))
      }
    }
  }
  return promise
}

// MARK: - Parsing

enum MetalParsing {
  static func pixelFormat(_ name: String) throws -> MTLPixelFormat {
    switch name {
    case "Invalid": return .invalid
    case "Depth24Unorm_Stencil8":
      // Depth24Unorm_Stencil8 exists only on some Macs; it is unavailable on iOS/tvOS.
      throw MetalKitError.unsupported(
        "Depth24Unorm_Stencil8 is not supported on iOS/tvOS. Use Depth32Float_Stencil8 instead."
      )
    default:
      guard let info = PixelFormats.byName[name] else {
        throw MetalKitError.invalidArgument("Unknown pixel format '\(name)'.")
      }
      return info.format
    }
  }

  static func pixelFormatName(_ format: MTLPixelFormat) -> String {
    if format == .invalid { return "Invalid" }
    return PixelFormats.info(format)?.name ?? "Unknown(\(format.rawValue))"
  }

  /// Color formats `CAMetalLayer` accepts for its drawables (and that `pixelFormat(_:)` can parse).
  /// Setting any other format (e.g. RG11B10Float, RGB9E5Float, RGBA32Float) throws `CAMetalLayerInvalid`.
  static func isDrawableFormat(_ format: MTLPixelFormat) -> Bool {
    switch format {
    case .bgra8Unorm, .bgra8Unorm_srgb, .rgba8Unorm, .rgba8Unorm_srgb, .rgb10a2Unorm, .rgba16Float:
      return true
    default:
      return false
    }
  }

  static func hasStencil(_ format: MTLPixelFormat) -> Bool {
    return format == .depth32Float_stencil8 || format == .stencil8
  }

  static func isDepth(_ format: MTLPixelFormat) -> Bool {
    return format == .depth32Float || format == .depth16Unorm || format == .depth32Float_stencil8
  }

  static func isDepthOrStencil(_ format: MTLPixelFormat) -> Bool {
    return isDepth(format) || format == .stencil8
  }

  static func textureUsage(_ names: [String]) throws -> MTLTextureUsage {
    var usage: MTLTextureUsage = []
    for name in names {
      switch name {
      case "ShaderRead": usage.insert(.shaderRead)
      case "ShaderWrite": usage.insert(.shaderWrite)
      case "RenderTarget": usage.insert(.renderTarget)
      case "PixelFormatView": usage.insert(.pixelFormatView)
      default: throw MetalKitError.invalidArgument("Unknown texture usage '\(name)'.")
      }
    }
    return usage.isEmpty ? .shaderRead : usage
  }

  static func textureStorageMode(_ name: String?) throws -> MTLStorageMode {
    switch name {
    case nil, "Shared": return .shared
    case "Private": return .private
    case "Managed":
      throw MetalKitError.unsupported("Managed storage is macOS-only. Use 'Shared' (the default) or 'Private'.")
    case let other?:
      throw MetalKitError.invalidArgument("Unknown storage mode '\(other)'.")
    }
  }

  static func bufferOptions(_ name: String?) throws -> MTLResourceOptions {
    switch name {
    case nil, "StorageModeShared", "CPUCacheModeDefaultCache": return .storageModeShared
    case "CPUCacheModeWriteCombined": return [.storageModeShared, .cpuCacheModeWriteCombined]
    case "StorageModePrivate": return .storageModePrivate
    case "StorageModeManaged":
      throw MetalKitError.unsupported(
        "StorageModeManaged is macOS-only. Use 'StorageModeShared' (the default) or 'StorageModePrivate'."
      )
    case let other?:
      throw MetalKitError.invalidArgument("Unknown buffer option '\(other)'.")
    }
  }

  static func blendFactor(_ name: String?, default fallback: MTLBlendFactor) throws -> MTLBlendFactor {
    switch name {
    case nil: return fallback
    case "Zero": return .zero
    case "One": return .one
    case "SourceColor": return .sourceColor
    case "OneMinusSourceColor": return .oneMinusSourceColor
    case "SourceAlpha": return .sourceAlpha
    case "OneMinusSourceAlpha": return .oneMinusSourceAlpha
    case "DestinationColor": return .destinationColor
    case "OneMinusDestinationColor": return .oneMinusDestinationColor
    case "DestinationAlpha": return .destinationAlpha
    case "OneMinusDestinationAlpha": return .oneMinusDestinationAlpha
    case "BlendColor": return .blendColor
    case "OneMinusBlendColor": return .oneMinusBlendColor
    case "BlendAlpha": return .blendAlpha
    case "OneMinusBlendAlpha": return .oneMinusBlendAlpha
    case "SourceAlphaSaturated": return .sourceAlphaSaturated
    case "Source1Color": return .source1Color
    case "OneMinusSource1Color": return .oneMinusSource1Color
    case "Source1Alpha": return .source1Alpha
    case "OneMinusSource1Alpha": return .oneMinusSource1Alpha
    case let other?: throw MetalKitError.invalidArgument("Unknown blend factor '\(other)'.")
    }
  }

  static func primitiveType(_ name: String?) throws -> MTLPrimitiveType {
    switch name {
    case nil, "Triangle": return .triangle
    case "TriangleStrip": return .triangleStrip
    case "Line": return .line
    case "LineStrip": return .lineStrip
    case "Point": return .point
    case let other?: throw MetalKitError.invalidArgument("Unknown primitive type '\(other)'.")
    }
  }

  static func blendOperation(_ name: String?) throws -> MTLBlendOperation {
    switch name {
    case nil, "Add": return .add
    case "Subtract": return .subtract
    case "ReverseSubtract": return .reverseSubtract
    case "Min": return .min
    case "Max": return .max
    case let other?: throw MetalKitError.invalidArgument("Unknown blend operation '\(other)'.")
    }
  }
}

// MARK: - Arguments

/// Converts a JavaScript number to an `Int`, rejecting non-integers instead of trapping.
func intArg(_ value: Double?, _ name: String, default fallback: Int) throws -> Int {
  guard let value else { return fallback }
  return try intArg(value, name)
}

func intArg(_ value: Double, _ name: String) throws -> Int {
  guard value.isFinite, value.rounded() == value, abs(value) <= 9_007_199_254_740_991 else {
    throw MetalKitError.invalidArgument("\(name) must be an integer, got \(value).")
  }
  return Int(value)
}

func optionalIntArg(_ value: Double?, _ name: String) throws -> Int? {
  guard let value else { return nil }
  return try intArg(value, name)
}

// MARK: - Records (native structs with the documented defaults applied)

struct SizeRecord {
  var width = 1
  var height = 1
  var depth = 1

  init() {}

  init(_ size: NativeThreadSize) throws {
    width = try intArg(size.width, "width", default: 1)
    height = try intArg(size.height, "height", default: 1)
    depth = try intArg(size.depth, "depth", default: 1)
  }

  var mtlSize: MTLSize {
    return MTLSize(width: width, height: height, depth: depth)
  }
}

struct TextureRegionRecord {
  var x = 0
  var y = 0
  var z = 0
  var width: Int? = nil
  var height: Int? = nil
  var depth: Int? = nil

  init() {}

  init(_ region: NativeTextureRegion?) throws {
    guard let region else { return }
    x = try intArg(region.x, "x", default: 0)
    y = try intArg(region.y, "y", default: 0)
    width = try optionalIntArg(region.width, "width")
    height = try optionalIntArg(region.height, "height")
    z = try intArg(region.z, "z", default: 0)
    depth = try optionalIntArg(region.depth, "depth")
  }
}

struct TextureTransferOptionsRecord {
  var bytesPerRow: Int? = nil
  var mipmapLevel = 0
  var slice = 0

  init() {}

  init(_ options: NativeTextureTransferOptions?) throws {
    guard let options else { return }
    bytesPerRow = try optionalIntArg(options.bytesPerRow, "bytesPerRow")
    mipmapLevel = try intArg(options.mipmapLevel, "mipmapLevel", default: 0)
    slice = try intArg(options.slice, "slice", default: 0)
  }
}

/// A threadgroup shape for `pipeline` that covers a grid of `grid` threads efficiently:
/// a full SIMD-width row (times as many rows as fit) for 2D/3D grids, the widest group for 1D grids.
func defaultThreadsPerThreadgroup(_ pipeline: MTLComputePipelineState, grid: MTLSize) -> MTLSize {
  let width = max(1, pipeline.threadExecutionWidth)
  let maxTotal = max(1, pipeline.maxTotalThreadsPerThreadgroup)
  if grid.height <= 1 && grid.depth <= 1 {
    return MTLSize(width: min(maxTotal, max(1, grid.width)), height: 1, depth: 1)
  }
  let rows = max(1, min(maxTotal / width, grid.height))
  return MTLSize(width: min(width, max(1, grid.width)), height: rows, depth: 1)
}

/// Encodes a dispatch of exactly `grid` threads. Apple4+ GPUs (every device iOS 16.4 runs on)
/// support non-uniform threadgroups; anything else gets whole threadgroups and must bounds-check.
func encodeDispatch(
  _ encoder: MTLComputeCommandEncoder, device: MTLDevice, grid: MTLSize, threadsPerThreadgroup group: MTLSize
) {
  if let family = GPUFamilies.appleFamily(4), device.supportsFamily(family) {
    encoder.dispatchThreads(grid, threadsPerThreadgroup: group)
  } else {
    let groups = MTLSize(
      width: (grid.width + group.width - 1) / group.width,
      height: (grid.height + group.height - 1) / group.height,
      depth: (grid.depth + group.depth - 1) / group.depth)
    encoder.dispatchThreadgroups(groups, threadsPerThreadgroup: group)
  }
}

struct DispatchOptionsRecord {
  var threadsPerThreadgroup: SizeRecord? = nil
  var textures: [String]? = nil

  init(_ options: NativeDispatchOptions?) throws {
    guard let options else { return }
    threadsPerThreadgroup = try options.threadsPerThreadgroup.map { try SizeRecord($0) }
    textures = options.textures
  }
}

// MARK: - Sendable helpers

/// Wraps non-Sendable Metal objects that are handed across threads in completion handlers.
/// Metal resources are safe to use from any thread; they simply are not annotated as Sendable.
struct UncheckedSendable<T>: @unchecked Sendable {
  let value: T
  init(_ value: T) {
    self.value = value
  }
}
