import Metal
import NitroModules
import UIKit

/// The `MunimMetalkitView` Nitro HybridView. Owns a `MetalHostView` (the MTKView host) and maps
/// props onto it. Props arrive on the main thread; a prop that is removed in JavaScript arrives as
/// `nil` and restores the documented default.
///
/// Event callbacks are applied immediately, while the props that can report errors through
/// `onError` (pixel formats, sample count) are applied in `afterUpdate()`, so an invalid value in
/// the first render still reaches an `onError` passed in the same render.
final class HybridMunimMetalkitView: HybridMunimMetalkitViewSpec, @unchecked Sendable {
  let view: MetalHostView

  private var formatsDirty = false
  private var bindingsDirty = false
  private var sceneDirty = false

  override init() {
    view = MainActor.assumeIsolated { MetalHostView() }
    super.init()
  }

  // MARK: Props

  var preferredFramesPerSecond: Double? {
    didSet {
      let fps = Self.int(preferredFramesPerSecond) ?? 60
      onMain { $0.preferredFramesPerSecond = fps }
    }
  }

  var enableSetNeedsDisplay: Bool? {
    didSet {
      let enabled = enableSetNeedsDisplay ?? false
      onMain { $0.enableSetNeedsDisplay = enabled }
    }
  }

  var paused: Bool? {
    didSet {
      let value = paused ?? false
      onMain { $0.paused = value }
    }
  }

  var autoResizeDrawable: Bool? {
    didSet {
      let autoResize = autoResizeDrawable ?? true
      onMain { $0.autoResizeDrawable = autoResize }
    }
  }

  /// `[width, height]`; anything else means "not set".
  var drawableSize: [Double]? {
    didSet {
      var size: CGSize?
      if let values = drawableSize, values.count >= 2 {
        size = CGSize(width: values[0], height: values[1])
      }
      onMain { $0.fixedDrawableSize = size }
    }
  }

  var colorPixelFormat: String? {
    didSet { formatsDirty = true }
  }

  var depthStencilPixelFormat: String? {
    didSet { formatsDirty = true }
  }

  var sampleCount: Double? {
    didSet { formatsDirty = true }
  }

  /// `[red, green, blue, alpha]`; anything else means the default (opaque black).
  var clearColor: [Double]? {
    didSet {
      var color = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
      if let values = clearColor, values.count >= 4 {
        color = MTLClearColor(red: values[0], green: values[1], blue: values[2], alpha: values[3])
      }
      onMain { $0.clearColor = color }
    }
  }

  // Binding props: resolved together in `afterUpdate()`, so ids that arrive in the same render
  // (pipeline + buffers + textures) are validated as one set.

  var renderPipelineId: String? {
    didSet { bindingsDirty = true }
  }

  var vertexCount: Double? {
    didSet { bindingsDirty = true }
  }

  var instanceCount: Double? {
    didSet { bindingsDirty = true }
  }

  var primitiveType: String? {
    didSet { bindingsDirty = true }
  }

  var computePipelineId: String? {
    didSet { bindingsDirty = true }
  }

  var computeThreads: [Double]? {
    didSet { bindingsDirty = true }
  }

  var buffers: [String]? {
    didSet { bindingsDirty = true }
  }

  var textures: [String]? {
    didSet { bindingsDirty = true }
  }

  var uniformBufferId: String? {
    didSet { bindingsDirty = true }
  }

  var indexBufferId: String? {
    didSet { bindingsDirty = true }
  }

  var indexType: String? {
    didSet { bindingsDirty = true }
  }

  var indexCount: Double? {
    didSet { bindingsDirty = true }
  }

  var cullMode: String? {
    didSet { bindingsDirty = true }
  }

  var frontFacingWinding: String? {
    didSet { bindingsDirty = true }
  }

  var samplers: [String]? {
    didSet { bindingsDirty = true }
  }

  var scene: String? {
    didSet { sceneDirty = true }
  }

  var camera: String? {
    didSet { sceneDirty = true }
  }

  var lighting: String? {
    didSet { sceneDirty = true }
  }

  var renderScale: Double? {
    didSet {
      let scale = renderScale ?? 1
      onMain { $0.renderScale = scale }
    }
  }

  var onLoad: ((_ event: NativeLoadEvent) -> Void)? {
    didSet {
      let callback = onLoad
      onMain { $0.onLoad = callback }
    }
  }

  var onRender: ((_ event: NativeFrameStats) -> Void)? {
    didSet {
      let callback = onRender
      onMain { $0.onRender = callback }
    }
  }

  var onError: ((_ event: NativeErrorEvent) -> Void)? {
    didSet {
      let callback = onError
      onMain { $0.onError = callback }
    }
  }

  var onAnimationComplete: ((_ event: NativeAnimationEvent) -> Void)? {
    didSet {
      let callback = onAnimationComplete
      onMain { view in
        view.onAnimationComplete = callback.map { callback in
          { callback(NativeAnimationEvent(animationId: $0, completed: $1)) }
        }
      }
    }
  }

  func afterUpdate() {
    if formatsDirty {
      formatsDirty = false
      let color = colorPixelFormat ?? "BGRA8Unorm"
      let depth = depthStencilPixelFormat ?? "Depth32Float"
      let samples = Self.int(sampleCount) ?? 1
      onMain { view in
        view.setColorPixelFormat(color)
        view.setDepthStencilPixelFormat(depth)
        view.setSampleCount(samples)
      }
    }
    if bindingsDirty {
      bindingsDirty = false
      let spec = ViewBindingSpec(
        renderPipelineId: renderPipelineId,
        computePipelineId: computePipelineId,
        computeThreads: computeThreads,
        buffers: buffers ?? [],
        textures: textures ?? [],
        uniformBufferId: uniformBufferId,
        vertexCount: vertexCount,
        instanceCount: instanceCount,
        primitiveType: primitiveType,
        samplers: samplers ?? [],
        indexBufferId: indexBufferId,
        indexType: indexType,
        indexCount: indexCount,
        cullMode: cullMode,
        frontFacingWinding: frontFacingWinding)
      onMain { $0.applyBindings(spec) }
    }
    if sceneDirty {
      sceneDirty = false
      let (scene, camera, lighting) = (scene, camera, lighting)
      onMain { $0.applyScene(scene: scene, camera: camera, lighting: lighting) }
    }
  }

  // MARK: Methods

  func takeScreenshot(options: NativeScreenshotOptions?) throws -> Promise<NativeScreenshot> {
    let result = options?.result ?? "base64"
    let promise = Promise<NativeScreenshot>()
    let view = self.view
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        view.captureScreenshot(result: result, promise: promise)
      }
    }
    return promise
  }

  func renderFrame() throws -> Promise<Void> {
    let view = self.view
    return runOnMain { view.renderFrame() }
  }

  // MARK: Helpers

  /// Applies a change to the host view. Props are set on the main thread; anything else hops there.
  private func onMain(_ body: @escaping @MainActor (MetalHostView) -> Void) {
    let view = self.view
    if Thread.isMainThread {
      MainActor.assumeIsolated { body(view) }
    } else {
      DispatchQueue.main.async { body(view) }
    }
  }

  private static func int(_ value: Double?) -> Int? {
    guard let value, value.isFinite, abs(value) < Double(Int32.max) else { return nil }
    return Int(value.rounded())
  }
}
