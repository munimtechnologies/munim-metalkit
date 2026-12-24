import Foundation
import Metal
import MetalKit
import NitroModules
import QuartzCore

/// The `MunimMetalkit` Nitro HybridObject.
///
/// Every async method validates and copies its JavaScript arguments synchronously (ArrayBuffers
/// from JavaScript are only valid during the call) and then runs off the JavaScript thread.
/// View-control methods run on the main thread. Errors carry a `[ERR_...]` code prefix that the
/// TypeScript wrapper turns into `error.code`.
///
/// `@unchecked Sendable`: every stored property is an immutable reference to the lock-protected
/// `MetalStore` or to the thread-safe MTLDevice/MTLCommandQueue holder.
final class HybridMunimMetalkit: HybridMunimMetalkitSpec, @unchecked Sendable {
  private let context = MetalContext.shared
  private let store = MetalStore.shared
  private var textures: ResourceRegistry<MTLTexture> { store.textures }
  private var buffers: ResourceRegistry<MTLBuffer> { store.buffers }
  private var libraries: ResourceRegistry<MTLLibrary> { store.libraries }
  private var computePipelines: ResourceRegistry<MTLComputePipelineState> { store.computePipelines }
  private var renderPipelines: ResourceRegistry<RenderPipelineEntry> { store.renderPipelines }
  /// Resources are tagged with the instance that created them (see `ResourceRegistry`).
  private var owner: ObjectIdentifier { ObjectIdentifier(self) }

  deinit {
    // Views keep strong references to whatever they bound, so they keep drawing.
    store.removeAll(owner: ObjectIdentifier(self))
  }

  // MARK: Device

  func isMetalAvailable() throws -> Bool {
    return context.device != nil
  }

  func getDeviceInfo() throws -> Promise<NativeDeviceInfo> {
    return runAsync {
      let device = try self.context.requireDevice()
      let threads = device.maxThreadsPerThreadgroup
      return NativeDeviceInfo(
        name: device.name,
        maxThreadsPerThreadgroup: NativeSize(
          width: Double(threads.width), height: Double(threads.height), depth: Double(threads.depth)),
        maxThreadgroupMemoryLength: Double(device.maxThreadgroupMemoryLength),
        maxBufferLength: Double(device.maxBufferLength),
        recommendedMaxWorkingSetSize: Double(device.recommendedMaxWorkingSetSize),
        hasUnifiedMemory: device.hasUnifiedMemory,
        gpuFamilies: GPUFamilies.supportedAppleFamilies(device))
    }
  }

  func getMetalCapabilities() throws -> Promise<NativeMetalCapabilities> {
    return runAsync {
      let device = try self.context.requireDevice()
      return MetalCapabilityProbe.nativeReport(device: device)
    }
  }

  // MARK: Descriptor-driven API (see Invoke.swift)

  func invoke(method: String, args: String, data: ArrayBuffer?) throws -> Promise<String> {
    let promise = Promise<String>()
    ExtendedAPI.invoke(method: method, json: args, data: data?.toData(copyIfNeeded: true), owner: owner) { result in
      do {
        promise.resolve(withResult: try ExtendedAPI.encode(try result.get()))
      } catch {
        promise.reject(withError: MetalKitError.wrap(error))
      }
    }
    return promise
  }

  func invokeBytes(method: String, args: String, data: ArrayBuffer?) throws -> Promise<ArrayBuffer> {
    let promise = Promise<ArrayBuffer>()
    ExtendedAPI.invokeBytes(method: method, json: args, data: data?.toData(copyIfNeeded: true), owner: owner) { result in
      do {
        promise.resolve(withResult: try ArrayBuffer.copy(data: try result.get()))
      } catch {
        promise.reject(withError: MetalKitError.wrap(error))
      }
    }
    return promise
  }

  // MARK: Textures

  func updateTexture(
    textureId: String, data: ArrayBuffer, region: NativeTextureRegion?, options: NativeTextureTransferOptions?
  ) throws -> Promise<Void> {
    // Shared textures: one copy, straight from the JavaScript ArrayBuffer into the texture, while
    // the borrowed ArrayBuffer is still valid (no intermediate Data copy and no thread hop).
    if let texture = try? textures.get(textureId), texture.storageMode != .private {
      return settledNow {
        let transfer = try TextureTransferOptionsRecord(options)
        let layout = try TextureTransfer.layout(texture, region: try TextureRegionRecord(region), options: transfer)
        try TextureTransfer.upload(
          texture, from: UnsafeRawPointer(data.data), count: data.size, layout: layout, options: transfer)
      }
    }
    let bytes = data.toData(copyIfNeeded: true)
    return runAsync {
      let texture = try self.textures.get(textureId)
      let transfer = try TextureTransferOptionsRecord(options)
      let layout = try TextureTransfer.layout(texture, region: try TextureRegionRecord(region), options: transfer)
      try bytes.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else {
          throw MetalKitError.invalidArgument("updateTexture: data is empty.")
        }
        try TextureTransfer.upload(texture, from: base, count: raw.count, layout: layout, options: transfer)
      }
    }
  }

  func readTexture(
    textureId: String, region: NativeTextureRegion?, options: NativeTextureTransferOptions?
  ) throws -> Promise<ArrayBuffer> {
    return runAsync {
      let texture = try self.textures.get(textureId)
      let transfer = try TextureTransferOptionsRecord(options)
      let layout = try TextureTransfer.layout(texture, region: try TextureRegionRecord(region), options: transfer)
      // Read straight into the ArrayBuffer handed to JavaScript.
      let result = ArrayBuffer.allocate(size: layout.byteCount)
      try TextureTransfer.read(texture, into: result.data, layout: layout, options: transfer)
      return result
    }
  }

  func generateMipmaps(textureId: String) throws -> Promise<Void> {
    return runAsync {
      let texture = try self.textures.get(textureId)
      guard texture.mipmapLevelCount > 1 else {
        throw MetalKitError.invalidArgument("Texture has a single mip level; create it with mipmapLevelCount > 1.")
      }
      try GPUTransfer.runBlit { $0.generateMipmaps(for: texture) }
    }
  }

  func releaseTexture(textureId: String) throws -> Promise<Void> {
    return runAsync {
      self.textures.remove(textureId)
    }
  }

  // MARK: Buffers

  func createBufferWithData(data: ArrayBuffer, options optionName: String?) throws -> Promise<NativeBuffer> {
    // Shared buffers: `makeBuffer(bytes:)` copies straight from the borrowed JavaScript memory,
    // once, during the call. (Copying into a Data first and allocating later cost a second copy.)
    if let options = try? MetalParsing.bufferOptions(optionName), !options.contains(.storageModePrivate) {
      return settledNow {
        let device = try self.context.requireDevice()
        guard data.size > 0 else {
          throw MetalKitError.invalidArgument("createBufferWithData: data is empty (Metal cannot create zero-length buffers).")
        }
        guard data.size <= device.maxBufferLength else {
          throw MetalKitError.invalidArgument("Buffer length exceeds maxBufferLength (\(device.maxBufferLength)).")
        }
        guard let buffer = device.makeBuffer(bytes: UnsafeRawPointer(data.data), length: data.size, options: options) else {
          throw MetalKitError.gpu("Failed to allocate a \(data.size)-byte buffer.")
        }
        return self.bufferInfo(buffer, id: self.buffers.insert(buffer, owner: self.owner))
      }
    }
    let bytes = data.toData(copyIfNeeded: true)
    return runAsync {
      let device = try self.context.requireDevice()
      let options = try MetalParsing.bufferOptions(optionName)
      guard !bytes.isEmpty else {
        throw MetalKitError.invalidArgument("createBufferWithData: data is empty (Metal cannot create zero-length buffers).")
      }
      let buffer: MTLBuffer
      if options.contains(.storageModePrivate) {
        guard let privateBuffer = device.makeBuffer(length: bytes.count, options: options) else {
          throw MetalKitError.gpu("Failed to allocate a \(bytes.count)-byte buffer.")
        }
        try self.writeBuffer(privateBuffer, data: bytes, offset: 0)
        buffer = privateBuffer
      } else {
        let made = bytes.withUnsafeBytes { raw -> MTLBuffer? in
          guard let base = raw.baseAddress else { return nil }
          return device.makeBuffer(bytes: base, length: raw.count, options: options)
        }
        guard let made else {
          throw MetalKitError.gpu("Failed to allocate a \(bytes.count)-byte buffer.")
        }
        buffer = made
      }
      return self.bufferInfo(buffer, id: self.buffers.insert(buffer, owner: self.owner))
    }
  }

  func updateBuffer(bufferId: String, data: ArrayBuffer, offset: Double?) throws -> Promise<Void> {
    // Shared buffers: a single memcpy from the borrowed JavaScript memory into `contents()`.
    if let buffer = try? buffers.get(bufferId), buffer.storageMode != .private {
      return settledNow {
        try self.writeShared(
          buffer, from: UnsafeRawPointer(data.data), count: data.size, offset: try intArg(offset, "offset", default: 0))
      }
    }
    let bytes = data.toData(copyIfNeeded: true)
    return runAsync {
      let buffer = try self.buffers.get(bufferId)
      try self.writeBuffer(buffer, data: bytes, offset: try intArg(offset, "offset", default: 0))
    }
  }

  func getBufferContents(bufferId: String) throws -> Promise<ArrayBuffer> {
    return runAsync {
      let buffer = try self.buffers.get(bufferId)
      return try self.readBuffer(buffer)
    }
  }

  func mapBuffer(bufferId: String) throws -> ArrayBuffer {
    let buffer = try buffers.get(bufferId)
    guard buffer.storageMode != .private else {
      throw MetalKitError.invalidArgument(
        "mapBuffer: Private buffers have no CPU-visible memory. Create the buffer with 'StorageModeShared'.")
    }
    // The ArrayBuffer aliases the MTLBuffer's memory; the closure keeps the buffer alive until
    // JavaScript garbage-collects the ArrayBuffer, even if the id is released earlier.
    let retained = UncheckedSendable(buffer)
    return ArrayBuffer.wrap(dataWithoutCopy: buffer.contents(), size: buffer.length) {
      withExtendedLifetime(retained) {}
    }
  }

  func releaseBuffer(bufferId: String) throws -> Promise<Void> {
    return runAsync {
      self.store.releaseBuffer(bufferId)
    }
  }

  // MARK: Shaders and pipelines

  func getShaderLibraryFunctionNames(libraryId: String) throws -> Promise<[String]> {
    return runAsync {
      return try self.libraries.get(libraryId).functionNames
    }
  }

  func releaseShaderLibrary(libraryId: String) throws -> Promise<Void> {
    return runAsync {
      self.libraries.remove(libraryId)
    }
  }

  func releaseComputePipelineState(pipelineId: String) throws -> Promise<Void> {
    return runAsync {
      self.computePipelines.remove(pipelineId)
    }
  }

  func dispatchCompute(
    pipelineId: String, buffers bufferIds: [String], threadgroups: NativeThreadSize, options: NativeDispatchOptions?
  ) throws -> Promise<NativeComputeDispatchResult> {
    let promise = Promise<NativeComputeDispatchResult>()
    metalWorkQueue.async {
      do {
        try self.dispatchCompute(
          pipelineId: pipelineId, bufferIds: bufferIds, threadgroups: try SizeRecord(threadgroups),
          options: try DispatchOptionsRecord(options), promise: promise)
      } catch {
        promise.reject(withError: MetalKitError.wrap(error))
      }
    }
    return promise
  }

  func releaseRenderPipelineState(pipelineId: String) throws -> Promise<Void> {
    return runAsync {
      self.renderPipelines.remove(pipelineId)
    }
  }

  // MARK: View control (applies to every mounted MunimMetalkitView)

  func startRendering() throws -> Promise<Void> {
    return runOnMain { MetalViewRegistry.views.forEach { $0.paused = false } }
  }

  func resumeRendering() throws -> Promise<Void> {
    return runOnMain { MetalViewRegistry.views.forEach { $0.paused = false } }
  }

  func stopRendering() throws -> Promise<Void> {
    return runOnMain { MetalViewRegistry.views.forEach { $0.paused = true } }
  }

  func pauseRendering() throws -> Promise<Void> {
    return runOnMain { MetalViewRegistry.views.forEach { $0.paused = true } }
  }

  func setNeedsDisplay() throws -> Promise<Void> {
    return runOnMain { MetalViewRegistry.views.forEach { $0.renderFrame() } }
  }

  func setPreferredFramesPerSecond(fps: Double) throws -> Promise<Void> {
    let value = try intArg(fps, "fps")
    return runOnMain { MetalViewRegistry.views.forEach { $0.preferredFramesPerSecond = value } }
  }

  func setClearColor(red: Double, green: Double, blue: Double, alpha: Double) throws -> Promise<Void> {
    return runOnMain {
      MetalViewRegistry.views.forEach { $0.clearColor = MTLClearColor(red: red, green: green, blue: blue, alpha: alpha) }
    }
  }

  func setDrawableSize(width: Double, height: Double) throws -> Promise<Void> {
    return runOnMain {
      MetalViewRegistry.views.forEach { $0.fixedDrawableSize = CGSize(width: width, height: height) }
    }
  }

  // MARK: Utilities

  func takeScreenshot(options: NativeScreenshotOptions?) throws -> Promise<NativeScreenshot> {
    let result = options?.result ?? "base64"
    let promise = Promise<NativeScreenshot>()
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        guard let view = MetalViewRegistry.mostRecent else {
          promise.reject(withError: MetalKitError.invalidArgument("No MunimMetalkitView is mounted."))
          return
        }
        view.captureScreenshot(result: result, promise: promise)
      }
    }
    return promise
  }

  func getPerformanceInfo() throws -> Promise<NativePerformanceInfo> {
    return runAsync {
      let device = self.context.device
      return NativePerformanceInfo(
        stats: PerformanceStats.shared.snapshot(),
        deviceName: device?.name,
        recommendedMaxWorkingSetSize: device.map { Double($0.recommendedMaxWorkingSetSize) },
        currentAllocatedSize: device.map { Double($0.currentAllocatedSize) },
        resourceCounts: NativeResourceCounts(
          textures: Double(self.textures.count(owner: self.owner)),
          buffers: Double(self.buffers.count(owner: self.owner)),
          shaderLibraries: Double(self.libraries.count(owner: self.owner)),
          computePipelines: Double(self.computePipelines.count(owner: self.owner)),
          renderPipelines: Double(self.renderPipelines.count(owner: self.owner))))
    }
  }

  // MARK: - Helpers

  /// Copies `count` bytes into a new owning ArrayBuffer for JavaScript.
  private func arrayBuffer(copying pointer: UnsafeMutableRawPointer, count: Int) -> ArrayBuffer {
    return ArrayBuffer.copy(of: UnsafePointer(pointer.assumingMemoryBound(to: UInt8.self)), size: count)
  }

  // MARK: Buffers

  private func bufferInfo(_ buffer: MTLBuffer, id: String) -> NativeBuffer {
    return NativeBuffer(
      id: id,
      length: Double(buffer.length),
      storageMode: buffer.storageMode == .private ? "Private" : "Shared")
  }

  private func writeShared(_ buffer: MTLBuffer, from source: UnsafeRawPointer, count: Int, offset: Int) throws {
    guard offset >= 0, offset + count <= buffer.length else {
      throw MetalKitError.invalidArgument(
        "Write of \(count) bytes at offset \(offset) overflows the \(buffer.length)-byte buffer.")
    }
    guard count > 0 else { return }
    buffer.contents().advanced(by: offset).copyMemory(from: source, byteCount: count)
  }

  private func writeBuffer(_ buffer: MTLBuffer, data: Data, offset: Int) throws {
    let count = data.count
    guard offset >= 0, offset + count <= buffer.length else {
      throw MetalKitError.invalidArgument(
        "Write of \(count) bytes at offset \(offset) overflows the \(buffer.length)-byte buffer.")
    }
    guard count > 0 else { return }
    try data.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return }
      if buffer.storageMode == .private {
        let staging = try GPUTransfer.staging(length: count, copying: base)
        try GPUTransfer.runBlit { $0.copy(from: staging, sourceOffset: 0, to: buffer, destinationOffset: offset, size: count) }
      } else {
        buffer.contents().advanced(by: offset).copyMemory(from: base, byteCount: count)
      }
    }
  }

  private func readBuffer(_ buffer: MTLBuffer) throws -> ArrayBuffer {
    if buffer.storageMode == .private {
      let staging = try GPUTransfer.staging(length: buffer.length)
      try GPUTransfer.runBlit { $0.copy(from: buffer, sourceOffset: 0, to: staging, destinationOffset: 0, size: buffer.length) }
      return arrayBuffer(copying: staging.contents(), count: buffer.length)
    }
    return arrayBuffer(copying: buffer.contents(), count: buffer.length)
  }

  // MARK: Compute

  /// Encodes one dispatch and commits it. The promise settles from the command buffer's completion
  /// handler, so no thread is blocked in `waitUntilCompleted()` while the GPU works.
  private func dispatchCompute(
    pipelineId: String, bufferIds: [String], threadgroups: SizeRecord, options: DispatchOptionsRecord,
    promise: Promise<NativeComputeDispatchResult>
  ) throws {
    let queue = try context.requireQueue()
    let pipeline = try computePipelines.get(pipelineId)
    let bindings = try ResolvedBindings(BindingsRecord(buffers: bufferIds, textures: options.textures), store: store)

    let groups = threadgroups.mtlSize
    guard groups.width > 0, groups.height > 0, groups.depth > 0 else {
      throw MetalKitError.invalidArgument("threadgroups dimensions must be greater than 0.")
    }
    let perGroup =
      options.threadsPerThreadgroup?.mtlSize
      ?? MTLSize(width: min(pipeline.threadExecutionWidth, pipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1)
    try validateThreadgroup(perGroup, pipeline: pipeline)

    guard let commandBuffer = queue.makeCommandBuffer(), let encoder = commandBuffer.makeComputeCommandEncoder() else {
      throw MetalKitError.gpu("Failed to create a compute command encoder.")
    }
    encoder.setComputePipelineState(pipeline)
    bindings.bind(to: encoder)
    encoder.dispatchThreadgroups(groups, threadsPerThreadgroup: perGroup)
    encoder.endEncoding()

    let cpuStart = CACurrentMediaTime()
    commandBuffer.addCompletedHandler { buffer in
      let cpuTime = (CACurrentMediaTime() - cpuStart) * 1000
      if buffer.status == .error {
        promise.reject(
          withError: MetalKitError.gpu("Compute dispatch failed: \(buffer.error?.localizedDescription ?? "unknown error")"))
        return
      }
      let gpuTime = gpuTimeMs(of: buffer)
      if let gpuTime {
        PerformanceStats.shared.recordCompute(gpuTimeMs: gpuTime)
      }
      promise.resolve(
        withResult: NativeComputeDispatchResult(
          gpuTimeMs: gpuTime,
          cpuTimeMs: cpuTime,
          threadgroups: NativeSize(width: Double(groups.width), height: Double(groups.height), depth: Double(groups.depth)),
          threadsPerThreadgroup: NativeSize(
            width: Double(perGroup.width), height: Double(perGroup.height), depth: Double(perGroup.depth))))
    }
    commandBuffer.commit()
  }

  private func validateThreadgroup(_ group: MTLSize, pipeline: MTLComputePipelineState) throws {
    let threadsPerGroup = group.width * group.height * group.depth
    guard group.width > 0, group.height > 0, group.depth > 0,
      threadsPerGroup <= pipeline.maxTotalThreadsPerThreadgroup
    else {
      throw MetalKitError.invalidArgument(
        "threadsPerThreadgroup (\(threadsPerGroup) threads) must be between 1 and \(pipeline.maxTotalThreadsPerThreadgroup).")
    }
  }
}
