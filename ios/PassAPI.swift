import Foundation
import Metal
import QuartzCore

// MARK: - Records

struct ComputeStepSpec: Decodable {
  var pipelineId: String?
  var threadgroups: SizeRecord?
  var threads: SizeRecord?
  var threadsPerThreadgroup: SizeRecord?
  var threadgroupMemoryLengths: [Int]?
  var indirectBufferId: String?
  var indirectBufferOffset: Int?
  var indirectCommandBufferId: String?
  var commandCount: Int?
  var repeatCount: Int?
  let bindings: BindingsRecord

  private enum CodingKeys: String, CodingKey {
    case pipelineId, threadgroups, threads, threadsPerThreadgroup, threadgroupMemoryLengths, indirectBufferId,
      indirectBufferOffset, indirectCommandBufferId, commandCount, repeatCount
  }

  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    pipelineId = try values.decodeIfPresent(String.self, forKey: .pipelineId)
    threadgroups = try values.decodeIfPresent(SizeRecord.self, forKey: .threadgroups)
    threads = try values.decodeIfPresent(SizeRecord.self, forKey: .threads)
    threadsPerThreadgroup = try values.decodeIfPresent(SizeRecord.self, forKey: .threadsPerThreadgroup)
    threadgroupMemoryLengths = try values.decodeIfPresent([Int].self, forKey: .threadgroupMemoryLengths)
    indirectBufferId = try values.decodeIfPresent(String.self, forKey: .indirectBufferId)
    indirectBufferOffset = try values.decodeIfPresent(Int.self, forKey: .indirectBufferOffset)
    indirectCommandBufferId = try values.decodeIfPresent(String.self, forKey: .indirectCommandBufferId)
    commandCount = try values.decodeIfPresent(Int.self, forKey: .commandCount)
    repeatCount = try values.decodeIfPresent(Int.self, forKey: .repeatCount)
    bindings = try BindingsRecord(from: decoder)
  }
}

struct RenderAttachmentRecord: Decodable {
  var textureId: String?
  var level: Int?
  var slice: Int?
  var depthPlane: Int?
  var loadAction: String?
  var storeAction: String?
  var clearColor: ColorRecord?
  var clearDepth: Double?
  var clearStencil: UInt32?
  var resolveTextureId: String?
  var resolveLevel: Int?
  var resolveSlice: Int?
}

struct ViewportRecord: Decodable {
  var x: Double?
  var y: Double?
  var width: Double
  var height: Double
  var near: Double?
  var far: Double?
}

struct RectRecord: Decodable {
  var x: Int?
  var y: Int?
  var width: Int
  var height: Int
}

struct DepthBiasRecord: Decodable {
  var bias: Float?
  var slopeScale: Float?
  var clamp: Float?
}

struct DrawRecord: Decodable {
  struct Fields: Decodable {
    var pipelineId: String?
    var primitiveType: String?
    var vertexStart: Int?
    var vertexCount: Int?
    var instanceCount: Int?
    var baseInstance: Int?
    var indexBufferId: String?
    var indexBufferOffset: Int?
    var indexType: String?
    var indexCount: Int?
    var baseVertex: Int?
    var indirectBufferId: String?
    var indirectBufferOffset: Int?
    var indirectCommandBufferId: String?
    var commandCount: Int?
    var meshThreadgroups: SizeRecord?
    var objectThreadsPerThreadgroup: SizeRecord?
    var meshThreadsPerThreadgroup: SizeRecord?
    var meshId: String?
    var depthStencilStateId: String?
    var stencilReference: UInt32?
    var cullMode: String?
    var frontFacingWinding: String?
    var fillMode: String?
    var depthClipMode: String?
    var depthBias: DepthBiasRecord?
    var viewport: ViewportRecord?
    var scissorRect: RectRecord?
    var blendColor: ColorRecord?
  }

  let fields: Fields
  let bindings: BindingsRecord

  init(from decoder: Decoder) throws {
    fields = try Fields(from: decoder)
    bindings = try BindingsRecord(from: decoder)
  }
}

struct BlitRecord: Decodable {
  var type: String
  var sourceId: String?
  var destinationId: String?
  var sourceOffset: Int?
  var destinationOffset: Int?
  var size: Int?
  var sourceSlice: Int?
  var sourceLevel: Int?
  var sourceOrigin: OriginRecord?
  var destinationSlice: Int?
  var destinationLevel: Int?
  var destinationOrigin: OriginRecord?
  var region: SizeRecord?
  var bytesPerRow: Int?
  var value: UInt8?
}

struct PassRecord: Decodable {
  enum Body {
    case compute([ComputeStepSpec], concurrent: Bool)
    case render(RenderPassRecord)
    case blit([BlitRecord])
    case effect(EffectPassRecord)
    case filter(ImageFilterRecord)
  }

  let type: String
  let label: String?
  let body: Body

  private enum CodingKeys: String, CodingKey { case type, label, steps, concurrent, operations }

  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    type = try values.decode(String.self, forKey: .type)
    label = try values.decodeIfPresent(String.self, forKey: .label)
    switch type {
    case "compute":
      body = .compute(
        try values.decode([ComputeStepSpec].self, forKey: .steps),
        concurrent: try values.decodeIfPresent(Bool.self, forKey: .concurrent) ?? false)
    case "render": body = .render(try RenderPassRecord(from: decoder))
    case "blit": body = .blit(try values.decode([BlitRecord].self, forKey: .operations))
    case "metalFX": body = .effect(try EffectPassRecord(from: decoder))
    case "imageFilter": body = .filter(try ImageFilterRecord(from: decoder))
    default:
      throw DecodingError.dataCorruptedError(forKey: .type, in: values, debugDescription: "unknown pass type '\(type)'")
    }
  }
}

struct RenderPassRecord: Decodable {
  var colorAttachments: [RenderAttachmentRecord]?
  var depthAttachment: RenderAttachmentRecord?
  var stencilAttachment: RenderAttachmentRecord?
  var sampleCount: Int?
  var width: Int?
  var height: Int?
  var renderTargetArrayLength: Int?
  var draws: [DrawRecord]?
}

struct EventValueRecord: Decodable {
  var eventId: String
  var value: UInt64
}

struct SubmitOptionsRecord: Decodable {
  var waitFor: [EventValueRecord]?
  var signal: [EventValueRecord]?
  var profile: Bool?
}

struct PassTiming: Encodable {
  let type: String
  let label: String?
  let gpuTimeMs: Nullable<Double>
}

struct SubmitResult: Encodable {
  let gpuTimeMs: Nullable<Double>
  let cpuTimeMs: Double
  let passes: [PassTiming]
}

struct BatchResult: Encodable {
  let gpuTimeMs: Nullable<Double>
  let cpuTimeMs: Double
  let dispatchCount: Int
}

// MARK: - Timestamps

/// GPU timestamps at the start and end of each pass (`MTLCounterSampleBuffer`).
final class PassTimer {
  let buffer: MTLCounterSampleBuffer
  private let device: MTLDevice
  private var start: (cpu: MTLTimestamp, gpu: MTLTimestamp) = (0, 0)

  init(device: MTLDevice, passCount: Int) throws {
    guard device.supportsCounterSampling(.atStageBoundary),
      let set = device.counterSets?.first(where: { $0.name == MTLCommonCounterSet.timestamp.rawValue })
    else {
      throw MetalKitError.unsupported("\(device.name) cannot sample GPU timestamps between passes.")
    }
    let descriptor = MTLCounterSampleBufferDescriptor()
    descriptor.counterSet = set
    descriptor.storageMode = .shared
    descriptor.sampleCount = passCount * 2
    do {
      buffer = try device.makeCounterSampleBuffer(descriptor: descriptor)
    } catch {
      throw MetalKitError.gpu("Failed to create the timestamp buffer: \(error.localizedDescription)")
    }
    self.device = device
    start = device.sampleTimestamps()
  }

  /// Milliseconds per pass, or nil for a pass that wrote no samples.
  func resolve(count: Int) -> [Double?] {
    guard let data = try? buffer.resolveCounterRange(0..<count * 2) else {
      return Array(repeating: nil, count: count)
    }
    // GPU ticks are converted with the CPU clock (nanoseconds) sampled around the submission.
    let end = device.sampleTimestamps()
    let ticks = Double(end.gpu &- start.gpu)
    let scale = ticks > 0 ? Double(end.cpu &- start.cpu) / ticks : 1
    return data.withUnsafeBytes { raw in
      let samples = raw.bindMemory(to: MTLCounterResultTimestamp.self)
      return (0..<count).map { index in
        guard samples.count >= (index + 1) * 2 else { return nil }
        let (begin, finish) = (samples[index * 2].timestamp, samples[index * 2 + 1].timestamp)
        guard begin != 0, begin != MTLCounterErrorValue, finish != MTLCounterErrorValue, finish >= begin else { return nil }
        return Double(finish - begin) * scale / 1_000_000
      }
    }
  }
}

extension MTLDevice {
  fileprivate func sampleTimestamps() -> (cpu: MTLTimestamp, gpu: MTLTimestamp) {
    var cpu: MTLTimestamp = 0
    var gpu: MTLTimestamp = 0
    __sampleTimestamps(&cpu, gpuTimestamp: &gpu)
    return (cpu, gpu)
  }
}

// MARK: - Encoding

/// Encodes passes into one command buffer. Every id is resolved and every range checked before the
/// first encoder is created: Metal aborts the process on many mistakes instead of returning errors.
struct PassEncoder {
  let device: MTLDevice
  let commandBuffer: MTLCommandBuffer
  let timer: PassTimer?
  private let store = MetalStore.shared

  init(device: MTLDevice, commandBuffer: MTLCommandBuffer, timer: PassTimer? = nil) {
    self.device = device
    self.commandBuffer = commandBuffer
    self.timer = timer
  }

  typealias Encode = () throws -> Void

  func prepare(_ pass: PassRecord, index: Int) throws -> Encode {
    switch pass.body {
    case .compute(let steps, let concurrent):
      let (encode, _) = try prepareCompute(steps, concurrent: concurrent, label: pass.label, index: index)
      return encode
    case .render(let record): return try prepareRender(record, label: pass.label, index: index)
    case .blit(let operations): return try prepareBlit(operations, label: pass.label, index: index)
    case .effect(let record):
      let effect = try store.effects.get(record.effectId)
      return { try effect.encode(record, into: commandBuffer) }
    case .filter(let record):
      let filter = try ImageFilters.prepare(record, device: device)
      return { filter(commandBuffer) }
    }
  }

  // MARK: Compute

  private struct Step {
    let spec: ComputeStepSpec
    let pipeline: MTLComputePipelineState?
    let bindings: ResolvedBindings
    let group: MTLSize
    let grid: MTLSize?
    let indirect: MTLBuffer?
    let commands: IndirectCommandBufferEntry?
    let repeatCount: Int
  }

  func prepareCompute(
    _ steps: [ComputeStepSpec], concurrent: Bool, label: String?, index: Int
  ) throws -> (encode: Encode, dispatchCount: Int) {
    guard !steps.isEmpty else {
      throw MetalKitError.invalidArgument("A compute pass needs at least one step.")
    }
    let resolved = try steps.map(resolve)
    let encode: Encode = {
      let descriptor = MTLComputePassDescriptor()
      descriptor.dispatchType = concurrent ? .concurrent : .serial
      if let timer, let sample = descriptor.sampleBufferAttachments[0] {
        sample.sampleBuffer = timer.buffer
        sample.startOfEncoderSampleIndex = index * 2
        sample.endOfEncoderSampleIndex = index * 2 + 1
      }
      guard let encoder = commandBuffer.makeComputeCommandEncoder(descriptor: descriptor) else {
        throw MetalKitError.gpu("Failed to create a compute command encoder.")
      }
      if let label { encoder.label = label }
      for step in resolved { encode(step, into: encoder) }
      encoder.endEncoding()
    }
    return (encode, resolved.reduce(0) { $0 + $1.repeatCount })
  }

  private func resolve(_ spec: ComputeStepSpec) throws -> Step {
    let targets: [Any?] = [spec.threadgroups, spec.threads, spec.indirectBufferId, spec.indirectCommandBufferId]
    guard targets.filter({ $0 != nil }).count == 1 else {
      throw MetalKitError.invalidArgument(
        "Each compute step needs exactly one of 'threadgroups', 'threads', 'indirectBufferId' or 'indirectCommandBufferId'.")
    }
    let repeatCount = spec.repeatCount ?? 1
    guard repeatCount >= 1, repeatCount <= 100_000 else {
      throw MetalKitError.invalidArgument("repeatCount must be between 1 and 100000.")
    }
    let bindings = try ResolvedBindings(spec.bindings)
    if let id = spec.indirectCommandBufferId {
      let commands = try store.indirectCommandBuffers.get(id)
      guard commands.isCompute else {
        throw MetalKitError.invalidArgument("The indirect command buffer holds render commands, not compute commands.")
      }
      try checkCommandCount(spec.commandCount, commands)
      return Step(
        spec: spec, pipeline: nil, bindings: bindings, group: MTLSize(), grid: nil, indirect: nil,
        commands: commands, repeatCount: repeatCount)
    }
    guard let pipelineId = spec.pipelineId else {
      throw MetalKitError.invalidArgument("Each compute step needs a pipelineId.")
    }
    let pipeline = try store.computePipelines.get(pipelineId)
    let threads = try spec.threads?.checked("threads")
    let grid = try threads ?? spec.threadgroups?.checked("threadgroups")
    for length in spec.threadgroupMemoryLengths ?? [] {
      guard length > 0, length % 16 == 0, length <= device.maxThreadgroupMemoryLength else {
        throw MetalKitError.invalidArgument(
          "threadgroupMemoryLengths must be multiples of 16, at most \(device.maxThreadgroupMemoryLength).")
      }
    }
    var indirect: MTLBuffer?
    if let id = spec.indirectBufferId {
      let buffer = try store.buffers.get(id)
      try checkIndirect(buffer, spec.indirectBufferOffset ?? 0, 12)
      indirect = buffer
    }
    return Step(
      spec: spec, pipeline: pipeline, bindings: bindings,
      group: try threadgroup(spec.threadsPerThreadgroup, pipeline: pipeline, grid: threads), grid: grid,
      indirect: indirect, commands: nil, repeatCount: repeatCount)
  }

  private func encode(_ step: Step, into encoder: MTLComputeCommandEncoder) {
    if let pipeline = step.pipeline { encoder.setComputePipelineState(pipeline) }
    step.bindings.bind(to: encoder)
    for (index, length) in (step.spec.threadgroupMemoryLengths ?? []).enumerated() {
      encoder.setThreadgroupMemoryLength(length, index: index)
    }
    if let commands = step.commands, !commands.resources.isEmpty {
      encoder.useResources(commands.resources, usage: [.read, .write])
    }
    for _ in 0..<step.repeatCount {
      if let commands = step.commands {
        encoder.executeCommandsInBuffer(commands.buffer, range: 0..<(step.spec.commandCount ?? commands.buffer.size))
      } else if let indirect = step.indirect {
        encoder.dispatchThreadgroups(
          indirectBuffer: indirect, indirectBufferOffset: step.spec.indirectBufferOffset ?? 0,
          threadsPerThreadgroup: step.group)
      } else if let grid = step.grid {
        if step.spec.threads != nil {
          encodeDispatch(encoder, device: device, grid: grid, threadsPerThreadgroup: step.group)
        } else {
          encoder.dispatchThreadgroups(grid, threadsPerThreadgroup: step.group)
        }
      }
    }
  }

  private func checkIndirect(_ buffer: MTLBuffer, _ offset: Int, _ size: Int) throws {
    guard offset % 4 == 0 else { throw MetalKitError.invalidArgument("indirectBufferOffset must be a multiple of 4.") }
    try checkRange(offset, size, in: buffer.length, "indirectBufferOffset")
  }

  private func checkCommandCount(_ count: Int?, _ commands: IndirectCommandBufferEntry) throws {
    guard let count else { return }
    guard count > 0, count <= commands.buffer.size else {
      throw MetalKitError.invalidArgument("commandCount must be between 1 and \(commands.buffer.size).")
    }
  }

  // MARK: Render

  private struct Target {
    var width: Int
    var height: Int
    var sampleCount: Int
    var formats: [MTLPixelFormat]
    var depth: MTLPixelFormat
    var stencil: MTLPixelFormat
  }

  private func loadAction(_ name: String?) throws -> MTLLoadAction {
    switch name {
    case nil, "Clear": return .clear
    case "Load": return .load
    case "DontCare": return .dontCare
    case let other?: throw MetalKitError.invalidArgument("Unknown loadAction '\(other)'.")
    }
  }

  private func storeAction(_ name: String?, default fallback: MTLStoreAction) throws -> MTLStoreAction {
    switch name {
    case nil: return fallback
    case "Store": return .store
    case "DontCare": return .dontCare
    case "MultisampleResolve": return .multisampleResolve
    case "StoreAndMultisampleResolve": return .storeAndMultisampleResolve
    case let other?: throw MetalKitError.invalidArgument("Unknown storeAction '\(other)'.")
    }
  }

  /// A render target that only lives in tile memory for the duration of the pass.
  private func transient(_ format: MTLPixelFormat, _ width: Int, _ height: Int, _ sampleCount: Int) throws -> MTLTexture {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: format, width: width, height: height, mipmapped: false)
    descriptor.textureType = sampleCount > 1 ? .type2DMultisample : .type2D
    descriptor.sampleCount = sampleCount
    descriptor.usage = .renderTarget
    #if targetEnvironment(simulator)
    descriptor.storageMode = .private
    #else
    descriptor.storageMode = .memoryless
    #endif
    guard let texture = device.makeTexture(descriptor: descriptor) else {
      throw MetalKitError.gpu("Failed to allocate a transient render target.")
    }
    return texture
  }

  private func attachmentTexture(_ id: String, _ level: Int, _ slice: Int, _ what: String) throws -> MTLTexture {
    let texture = try store.textures.get(id)
    guard texture.usage.contains(.renderTarget) else {
      throw MetalKitError.invalidArgument("\(what) needs a texture created with the 'RenderTarget' usage.")
    }
    let isCube = texture.textureType == .typeCube || texture.textureType == .typeCubeArray
    guard level >= 0, level < texture.mipmapLevelCount, slice >= 0, slice < texture.arrayLength * (isCube ? 6 : 1) else {
      throw MetalKitError.invalidArgument("\(what): level or slice is out of range.")
    }
    return texture
  }

  private func prepareRender(_ record: RenderPassRecord, label: String?, index: Int) throws -> Encode {
    let pass = MTLRenderPassDescriptor()
    var size: (Int, Int)?
    var sampleCount = record.sampleCount ?? 1
    guard sampleCount >= 1, device.supportsTextureSampleCount(sampleCount) else {
      throw MetalKitError.unsupported("sampleCount \(sampleCount) is not supported by \(device.name).")
    }
    func note(_ texture: MTLTexture, _ level: Int, _ what: String) throws {
      let next = (max(1, texture.width >> level), max(1, texture.height >> level))
      if let size, size != next {
        throw MetalKitError.invalidArgument("\(what) is \(next.0)x\(next.1), but another attachment is \(size.0)x\(size.1).")
      }
      size = next
    }

    let colors = record.colorAttachments ?? []
    guard colors.count <= 8 else { throw MetalKitError.invalidArgument("At most 8 color attachments are supported.") }
    var formats: [MTLPixelFormat] = []
    for (slot, attachment) in colors.enumerated() {
      guard let id = attachment.textureId, let target = pass.colorAttachments[slot] else {
        formats.append(.invalid)
        continue
      }
      let what = "colorAttachments[\(slot)]"
      let (level, slice) = (attachment.level ?? 0, attachment.slice ?? 0)
      let texture = try attachmentTexture(id, level, slice, what)
      guard !MetalParsing.isDepthOrStencil(texture.pixelFormat) else {
        throw MetalKitError.invalidArgument("\(what) has a depth/stencil format.")
      }
      try note(texture, level, what)
      formats.append(texture.pixelFormat)
      target.loadAction = try loadAction(attachment.loadAction)
      target.clearColor = attachment.clearColor?.mtl ?? MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
      if texture.sampleCount > 1 {
        sampleCount = texture.sampleCount
        target.texture = texture
        target.level = level
        target.slice = slice
        if let resolveId = attachment.resolveTextureId {
          let (resolveLevel, resolveSlice) = (attachment.resolveLevel ?? 0, attachment.resolveSlice ?? 0)
          let resolve = try attachmentTexture(resolveId, resolveLevel, resolveSlice, "\(what) resolve texture")
          guard resolve.sampleCount == 1, resolve.pixelFormat == texture.pixelFormat else {
            throw MetalKitError.invalidArgument("\(what): the resolve texture must be single-sampled with the same format.")
          }
          target.resolveTexture = resolve
          target.resolveLevel = resolveLevel
          target.resolveSlice = resolveSlice
        }
        target.storeAction = try storeAction(
          attachment.storeAction, default: target.resolveTexture == nil ? .store : .multisampleResolve)
      } else if sampleCount > 1 {
        // `sampleCount` on the pass: render into transient multisample memory and resolve.
        guard target.loadAction != .load else {
          throw MetalKitError.invalidArgument("\(what): loadAction 'Load' cannot be combined with the pass's sampleCount.")
        }
        guard size != nil else { continue }
        target.texture = try transient(texture.pixelFormat, size!.0, size!.1, sampleCount)
        target.resolveTexture = texture
        target.resolveLevel = level
        target.resolveSlice = slice
        target.storeAction = .multisampleResolve
      } else {
        target.texture = texture
        target.level = level
        if texture.textureType == .type3D {
          let plane = attachment.depthPlane ?? 0
          guard (0..<max(1, texture.depth >> level)).contains(plane) else {
            throw MetalKitError.invalidArgument("\(what): depthPlane is out of range.")
          }
          target.depthPlane = plane
        } else {
          target.slice = slice
        }
        target.storeAction = try storeAction(attachment.storeAction, default: .store)
      }
      if target.storeAction == .multisampleResolve || target.storeAction == .storeAndMultisampleResolve,
        target.resolveTexture == nil
      {
        throw MetalKitError.invalidArgument("\(what): a resolving storeAction needs a resolveTextureId.")
      }
    }

    func depthStencil(
      _ attachment: RenderAttachmentRecord, _ target: MTLRenderPassAttachmentDescriptor, _ what: String
    ) throws -> MTLPixelFormat {
      target.loadAction = try loadAction(attachment.loadAction)
      let texture: MTLTexture
      if let id = attachment.textureId {
        let (level, slice) = (attachment.level ?? 0, attachment.slice ?? 0)
        texture = try attachmentTexture(id, level, slice, what)
        try note(texture, level, what)
        target.level = level
        target.slice = slice
        target.storeAction = try storeAction(attachment.storeAction, default: .store)
      } else {
        guard let extent = size ?? record.width.flatMap({ width in record.height.map { (width, $0) } }) else {
          throw MetalKitError.invalidArgument("\(what) without a textureId needs a color attachment to take its size from.")
        }
        guard target.loadAction != .load else {
          throw MetalKitError.invalidArgument("\(what) without a textureId cannot be loaded.")
        }
        let format: MTLPixelFormat = target is MTLRenderPassStencilAttachmentDescriptor ? .stencil8 : .depth32Float
        texture = try transient(format, extent.0, extent.1, sampleCount)
        target.storeAction = .dontCare
      }
      target.texture = texture
      return texture.pixelFormat
    }
    var depth = MTLPixelFormat.invalid
    var stencil = MTLPixelFormat.invalid
    if let attachment = record.depthAttachment {
      depth = try depthStencil(attachment, pass.depthAttachment, "depthAttachment")
      guard MetalParsing.isDepth(depth) else {
        throw MetalKitError.invalidArgument("depthAttachment needs a depth format.")
      }
      pass.depthAttachment.clearDepth = attachment.clearDepth ?? 1
    }
    if let attachment = record.stencilAttachment {
      stencil = try depthStencil(attachment, pass.stencilAttachment, "stencilAttachment")
      guard MetalParsing.hasStencil(stencil) else {
        throw MetalKitError.invalidArgument("stencilAttachment needs a stencil format.")
      }
      pass.stencilAttachment.clearStencil = attachment.clearStencil ?? 0
    }
    if size == nil {
      guard let width = record.width, let height = record.height, width > 0, height > 0 else {
        throw MetalKitError.invalidArgument("A render pass without attachments needs a width and height.")
      }
      pass.renderTargetWidth = width
      pass.renderTargetHeight = height
      pass.defaultRasterSampleCount = sampleCount
      size = (width, height)
    }
    if let length = record.renderTargetArrayLength {
      guard length > 0 else { throw MetalKitError.invalidArgument("renderTargetArrayLength must be positive.") }
      pass.renderTargetArrayLength = length
    }
    if let timer, let sample = pass.sampleBufferAttachments[0] {
      sample.sampleBuffer = timer.buffer
      sample.startOfVertexSampleIndex = index * 2
      sample.endOfVertexSampleIndex = MTLCounterDontSample
      sample.startOfFragmentSampleIndex = MTLCounterDontSample
      sample.endOfFragmentSampleIndex = index * 2 + 1
    }

    let target = Target(
      width: size!.0, height: size!.1, sampleCount: sampleCount, formats: formats, depth: depth, stencil: stencil)
    let draws = try (record.draws ?? []).map { try prepareDraw($0, target: target) }
    return {
      guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
        throw MetalKitError.gpu("Failed to create a render command encoder.")
      }
      if let label { encoder.label = label }
      for draw in draws { draw(encoder) }
      encoder.endEncoding()
    }
  }

  private func check(_ pipeline: RenderPipelineEntry, target: Target) throws {
    let count = max(pipeline.colorPixelFormats.count, target.formats.count)
    for slot in 0..<count {
      let wanted = slot < pipeline.colorPixelFormats.count ? pipeline.colorPixelFormats[slot] : .invalid
      let actual = slot < target.formats.count ? target.formats[slot] : .invalid
      if wanted != actual {
        throw MetalKitError.invalidArgument(
          "The render pipeline's color attachment \(slot) is \(MetalParsing.pixelFormatName(wanted)) but the pass's is "
            + "\(MetalParsing.pixelFormatName(actual)).")
      }
    }
    for (name, wanted, actual) in [
      ("depth", pipeline.depthPixelFormat, target.depth), ("stencil", pipeline.stencilPixelFormat, target.stencil),
    ] where wanted != actual {
      throw MetalKitError.invalidArgument(
        "The render pipeline's \(name) format is \(MetalParsing.pixelFormatName(wanted)) but the pass's is "
          + "\(MetalParsing.pixelFormatName(actual)).")
    }
    if pipeline.sampleCount != target.sampleCount {
      throw MetalKitError.invalidArgument(
        "The render pipeline's sampleCount is \(pipeline.sampleCount) but the pass's is \(target.sampleCount).")
    }
  }

  private func prepareDraw(_ record: DrawRecord, target: Target) throws -> (MTLRenderCommandEncoder) -> Void {
    let draw = record.fields
    let bindings = try ResolvedBindings(record.bindings)
    var actions: [(MTLRenderCommandEncoder) -> Void] = []

    // Fixed-function state. Everything is set for every draw, so a draw never inherits state.
    let depthStencil = try draw.depthStencilStateId.map { try store.depthStencilStates.get($0) }
    let cull: MTLCullMode
    switch draw.cullMode {
    case nil, "None": cull = .none
    case "Front": cull = .front
    case "Back": cull = .back
    case let other?: throw MetalKitError.invalidArgument("Unknown cullMode '\(other)'.")
    }
    let winding: MTLWinding
    switch draw.frontFacingWinding {
    case nil, "Clockwise": winding = .clockwise
    case "CounterClockwise": winding = .counterClockwise
    case let other?: throw MetalKitError.invalidArgument("Unknown frontFacingWinding '\(other)'.")
    }
    let fill: MTLTriangleFillMode
    switch draw.fillMode {
    case nil, "Fill": fill = .fill
    case "Lines": fill = .lines
    case let other?: throw MetalKitError.invalidArgument("Unknown fillMode '\(other)'.")
    }
    let clip: MTLDepthClipMode
    switch draw.depthClipMode {
    case nil, "Clip": clip = .clip
    case "Clamp": clip = .clamp
    case let other?: throw MetalKitError.invalidArgument("Unknown depthClipMode '\(other)'.")
    }
    let scissor = MTLScissorRect(
      x: draw.scissorRect?.x ?? 0, y: draw.scissorRect?.y ?? 0,
      width: draw.scissorRect?.width ?? target.width, height: draw.scissorRect?.height ?? target.height)
    guard scissor.x >= 0, scissor.y >= 0, scissor.width >= 0, scissor.height >= 0,
      scissor.x + scissor.width <= target.width, scissor.y + scissor.height <= target.height
    else {
      throw MetalKitError.invalidArgument("scissorRect is outside the \(target.width)x\(target.height) render target.")
    }
    let viewport = MTLViewport(
      originX: draw.viewport?.x ?? 0, originY: draw.viewport?.y ?? 0,
      width: draw.viewport?.width ?? Double(target.width), height: draw.viewport?.height ?? Double(target.height),
      znear: draw.viewport?.near ?? 0, zfar: draw.viewport?.far ?? 1)
    let blend = draw.blendColor?.simd ?? SIMD4(repeating: 0)
    let bias = draw.depthBias
    let reference = draw.stencilReference ?? 0
    let defaultDepthStencil = depthStencil ?? Self.passThroughDepthStencil(device)
    actions.append { encoder in
      if let defaultDepthStencil { encoder.setDepthStencilState(defaultDepthStencil) }
      encoder.setStencilReferenceValue(reference)
      encoder.setCullMode(cull)
      encoder.setFrontFacing(winding)
      encoder.setTriangleFillMode(fill)
      encoder.setDepthClipMode(clip)
      encoder.setDepthBias(bias?.bias ?? 0, slopeScale: bias?.slopeScale ?? 0, clamp: bias?.clamp ?? 0)
      encoder.setViewport(viewport)
      encoder.setScissorRect(scissor)
      encoder.setBlendColor(red: blend.x, green: blend.y, blue: blend.z, alpha: blend.w)
    }

    if let id = draw.indirectCommandBufferId {
      let commands = try store.indirectCommandBuffers.get(id)
      guard !commands.isCompute else {
        throw MetalKitError.invalidArgument("The indirect command buffer holds compute commands, not render commands.")
      }
      try checkCommandCount(draw.commandCount, commands)
      for pipeline in commands.renderPipelines { try check(pipeline, target: target) }
      actions.append { encoder in
        bindings.bind(to: encoder, mesh: false)
        if !commands.resources.isEmpty {
          encoder.useResources(commands.resources, usage: [.read], stages: [.vertex, .fragment])
        }
        encoder.executeCommandsInBuffer(commands.buffer, range: 0..<(draw.commandCount ?? commands.buffer.size))
      }
      return { encoder in actions.forEach { $0(encoder) } }
    }

    guard let pipelineId = draw.pipelineId else {
      throw MetalKitError.invalidArgument("Each draw needs a pipelineId.")
    }
    let pipeline = try store.renderPipelines.get(pipelineId)
    try check(pipeline, target: target)
    actions.append { encoder in
      encoder.setRenderPipelineState(pipeline.state)
      bindings.bind(to: encoder, mesh: pipeline.isMesh)
    }

    if pipeline.isMesh {
      guard let groups = try draw.meshThreadgroups?.checked("meshThreadgroups") else {
        throw MetalKitError.invalidArgument("Drawing with a mesh pipeline needs meshThreadgroups.")
      }
      let object = try (draw.objectThreadsPerThreadgroup ?? SizeRecord()).checked("objectThreadsPerThreadgroup")
      let mesh = try (draw.meshThreadsPerThreadgroup ?? SizeRecord()).checked("meshThreadsPerThreadgroup")
      let limits = (pipeline.state.maxTotalThreadsPerObjectThreadgroup, pipeline.state.maxTotalThreadsPerMeshThreadgroup)
      guard limits.0 == 0 || object.width * object.height * object.depth <= limits.0,
        mesh.width * mesh.height * mesh.depth <= limits.1
      else {
        throw MetalKitError.invalidArgument(
          "The pipeline allows \(limits.0) object threads and \(limits.1) mesh threads per threadgroup.")
      }
      actions.append { encoder in
        encoder.drawMeshThreadgroups(
          groups, threadsPerObjectThreadgroup: object, threadsPerMeshThreadgroup: mesh)
      }
      return { encoder in actions.forEach { $0(encoder) } }
    }

    let primitive = try MetalParsing.primitiveType(draw.primitiveType)
    let instances = draw.instanceCount ?? 1
    let baseInstance = draw.baseInstance ?? 0
    guard instances >= 1, baseInstance >= 0 else {
      throw MetalKitError.invalidArgument("instanceCount must be at least 1 and baseInstance at least 0.")
    }
    if let id = draw.meshId {
      let mesh = try store.meshes.get(id)
      actions.append { mesh.draw($0, instanceCount: instances, baseInstance: baseInstance) }
      return { encoder in actions.forEach { $0(encoder) } }
    }

    let indirect = try draw.indirectBufferId.map { try store.buffers.get($0) }
    let indirectOffset = draw.indirectBufferOffset ?? 0
    if let indexId = draw.indexBufferId {
      let indices = try store.buffers.get(indexId)
      let (type, bytes) = try MetalParsing.indexType(draw.indexType)
      let offset = draw.indexBufferOffset ?? 0
      guard offset % bytes == 0 else {
        throw MetalKitError.invalidArgument("indexBufferOffset must be a multiple of the index size.")
      }
      let count = draw.indexCount ?? max(0, indices.length - offset) / bytes
      try checkRange(offset, count * bytes, in: indices.length, "indexCount")
      if let indirect {
        try checkIndirect(indirect, indirectOffset, 20)
        actions.append {
          $0.drawIndexedPrimitives(
            type: primitive, indexType: type, indexBuffer: indices, indexBufferOffset: offset, indirectBuffer: indirect,
            indirectBufferOffset: indirectOffset)
        }
      } else if count > 0 {
        actions.append {
          $0.drawIndexedPrimitives(
            type: primitive, indexCount: count, indexType: type, indexBuffer: indices, indexBufferOffset: offset,
            instanceCount: instances, baseVertex: draw.baseVertex ?? 0, baseInstance: baseInstance)
        }
      }
    } else if let indirect {
      try checkIndirect(indirect, indirectOffset, 16)
      actions.append {
        $0.drawPrimitives(type: primitive, indirectBuffer: indirect, indirectBufferOffset: indirectOffset)
      }
    } else {
      let (start, count) = (draw.vertexStart ?? 0, draw.vertexCount ?? 3)
      guard start >= 0, count >= 0 else {
        throw MetalKitError.invalidArgument("vertexStart and vertexCount must not be negative.")
      }
      if count > 0 {
        actions.append {
          $0.drawPrimitives(
            type: primitive, vertexStart: start, vertexCount: count, instanceCount: instances, baseInstance: baseInstance)
        }
      }
    }
    return { encoder in actions.forEach { $0(encoder) } }
  }

  /// Always passes and writes nothing: Metal's own default, set explicitly between draws.
  private static let lock = NSLock()
  nonisolated(unsafe) private static var passThrough: MTLDepthStencilState?
  private static func passThroughDepthStencil(_ device: MTLDevice) -> MTLDepthStencilState? {
    return lock.withLock {
      if passThrough == nil { passThrough = device.makeDepthStencilState(descriptor: MTLDepthStencilDescriptor()) }
      return passThrough
    }
  }

  // MARK: Blit

  private func prepareBlit(_ operations: [BlitRecord], label: String?, index: Int) throws -> Encode {
    let prepared = try operations.map(prepareBlit)
    return {
      let descriptor = MTLBlitPassDescriptor()
      if let timer, let sample = descriptor.sampleBufferAttachments[0] {
        sample.sampleBuffer = timer.buffer
        sample.startOfEncoderSampleIndex = index * 2
        sample.endOfEncoderSampleIndex = index * 2 + 1
      }
      guard let encoder = commandBuffer.makeBlitCommandEncoder(descriptor: descriptor) else {
        throw MetalKitError.gpu("Failed to create a blit command encoder.")
      }
      if let label { encoder.label = label }
      for operation in prepared { operation(encoder) }
      encoder.endEncoding()
    }
  }

  private func prepareBlit(_ record: BlitRecord) throws -> (MTLBlitCommandEncoder) -> Void {
    func id(_ value: String?, _ name: String) throws -> String {
      guard let value else { throw MetalKitError.invalidArgument("\(record.type) needs a \(name).") }
      return value
    }
    let (sourceOffset, destinationOffset) = (record.sourceOffset ?? 0, record.destinationOffset ?? 0)
    let (sourceSlice, sourceLevel) = (record.sourceSlice ?? 0, record.sourceLevel ?? 0)
    let (targetSlice, targetLevel) = (record.destinationSlice ?? 0, record.destinationLevel ?? 0)
    let sourceOrigin = record.sourceOrigin?.mtl ?? MTLOrigin()
    let targetOrigin = record.destinationOrigin?.mtl ?? MTLOrigin()

    /// The copied region, checked against a texture's level and slice.
    func region(_ texture: MTLTexture, _ level: Int, _ slice: Int, _ origin: MTLOrigin) throws -> MTLSize {
      let isCube = texture.textureType == .typeCube || texture.textureType == .typeCubeArray
      guard level >= 0, level < texture.mipmapLevelCount, slice >= 0, slice < texture.arrayLength * (isCube ? 6 : 1) else {
        throw MetalKitError.invalidArgument("\(record.type): level or slice is out of range.")
      }
      let full = MTLSize(
        width: max(1, texture.width >> level), height: max(1, texture.height >> level),
        depth: max(1, texture.depth >> level))
      let size = try record.region?.checked("region")
        ?? MTLSize(width: full.width - origin.x, height: full.height - origin.y, depth: full.depth - origin.z)
      guard origin.x >= 0, origin.y >= 0, origin.z >= 0, size.width > 0, size.height > 0, size.depth > 0,
        origin.x + size.width <= full.width, origin.y + size.height <= full.height, origin.z + size.depth <= full.depth
      else {
        throw MetalKitError.invalidArgument("\(record.type): the region is outside the texture.")
      }
      return size
    }
    func layout(_ texture: MTLTexture, _ size: MTLSize, _ buffer: MTLBuffer, _ offset: Int) throws -> (Int, Int) {
      guard let info = PixelFormats.info(texture.pixelFormat), info.blockBytes > 0 else {
        throw MetalKitError.unsupported("\(MetalParsing.pixelFormatName(texture.pixelFormat)) cannot be copied to or from a buffer.")
      }
      let columns = (size.width + info.blockWidth - 1) / info.blockWidth
      let rows = (size.height + info.blockHeight - 1) / info.blockHeight
      let bytesPerRow = record.bytesPerRow ?? columns * info.blockBytes
      guard bytesPerRow >= columns * info.blockBytes, bytesPerRow % info.blockBytes == 0 else {
        throw MetalKitError.invalidArgument("\(record.type): bytesPerRow is too small or not a multiple of the pixel size.")
      }
      try checkRange(offset, bytesPerRow * rows * size.depth, in: buffer.length, record.type)
      return (bytesPerRow, bytesPerRow * rows)
    }

    switch record.type {
    case "copyBuffer":
      let source = try store.buffers.get(try id(record.sourceId, "sourceId"))
      let target = try store.buffers.get(try id(record.destinationId, "destinationId"))
      let size = record.size ?? min(source.length - sourceOffset, target.length - destinationOffset)
      try checkRange(sourceOffset, size, in: source.length, "copyBuffer source")
      try checkRange(destinationOffset, size, in: target.length, "copyBuffer destination")
      return { $0.copy(from: source, sourceOffset: sourceOffset, to: target, destinationOffset: destinationOffset, size: size) }
    case "fillBuffer":
      let target = try store.buffers.get(try id(record.destinationId, "destinationId"))
      let size = record.size ?? target.length - destinationOffset
      try checkRange(destinationOffset, size, in: target.length, "fillBuffer")
      let value = record.value ?? 0
      return { if size > 0 { $0.fill(buffer: target, range: destinationOffset..<destinationOffset + size, value: value) } }
    case "copyTexture":
      let source = try store.textures.get(try id(record.sourceId, "sourceId"))
      let target = try store.textures.get(try id(record.destinationId, "destinationId"))
      guard source.pixelFormat == target.pixelFormat, source.sampleCount == target.sampleCount else {
        throw MetalKitError.invalidArgument("copyTexture needs textures with the same pixel format and sample count.")
      }
      let size = try region(source, sourceLevel, sourceSlice, sourceOrigin)
      let width = max(1, target.width >> max(0, targetLevel)), height = max(1, target.height >> max(0, targetLevel))
      _ = try region(target, targetLevel, targetSlice, targetOrigin)
      guard targetOrigin.x + size.width <= width, targetOrigin.y + size.height <= height,
        targetOrigin.z + size.depth <= max(1, target.depth >> targetLevel)
      else {
        throw MetalKitError.invalidArgument("copyTexture: the region does not fit in the destination texture.")
      }
      return {
        $0.copy(
          from: source, sourceSlice: sourceSlice, sourceLevel: sourceLevel, sourceOrigin: sourceOrigin, sourceSize: size,
          to: target, destinationSlice: targetSlice, destinationLevel: targetLevel, destinationOrigin: targetOrigin)
      }
    case "copyBufferToTexture":
      let source = try store.buffers.get(try id(record.sourceId, "sourceId"))
      let target = try store.textures.get(try id(record.destinationId, "destinationId"))
      let size = try region(target, targetLevel, targetSlice, targetOrigin)
      let (row, image) = try layout(target, size, source, sourceOffset)
      return {
        $0.copy(
          from: source, sourceOffset: sourceOffset, sourceBytesPerRow: row, sourceBytesPerImage: image, sourceSize: size,
          to: target, destinationSlice: targetSlice, destinationLevel: targetLevel, destinationOrigin: targetOrigin)
      }
    case "copyTextureToBuffer":
      let source = try store.textures.get(try id(record.sourceId, "sourceId"))
      let target = try store.buffers.get(try id(record.destinationId, "destinationId"))
      let size = try region(source, sourceLevel, sourceSlice, sourceOrigin)
      let (row, image) = try layout(source, size, target, destinationOffset)
      return {
        $0.copy(
          from: source, sourceSlice: sourceSlice, sourceLevel: sourceLevel, sourceOrigin: sourceOrigin, sourceSize: size,
          to: target, destinationOffset: destinationOffset, destinationBytesPerRow: row, destinationBytesPerImage: image)
      }
    case "generateMipmaps":
      let target = try store.textures.get(try id(record.destinationId, "destinationId"))
      guard target.mipmapLevelCount > 1 else {
        throw MetalKitError.invalidArgument("generateMipmaps needs a texture with more than one mip level.")
      }
      return { $0.generateMipmaps(for: target) }
    default:
      throw MetalKitError.invalidArgument("Unknown blit operation '\(record.type)'.")
    }
  }
}

// MARK: - Handlers

extension ExtendedAPI {
  /// Commits and replies from the completion handler; no thread waits for the GPU.
  static func commit(
    _ commandBuffer: MTLCommandBuffer, what: String, reply: @escaping InvokeReply,
    result: @escaping (_ gpuTimeMs: Double?, _ cpuTimeMs: Double) throws -> any Encodable
  ) {
    let start = CACurrentMediaTime()
    commandBuffer.addCompletedHandler { buffer in
      let cpuTime = (CACurrentMediaTime() - start) * 1000
      if buffer.status == .error {
        reply(.failure(MetalKitError.gpu("\(what) failed: \(buffer.error?.localizedDescription ?? "unknown error")")))
        return
      }
      reply(Result { try result(gpuTimeMs(of: buffer), cpuTime) })
    }
    commandBuffer.commit()
  }

  static func makeCommandBuffer() throws -> (MTLDevice, MTLCommandBuffer) {
    let device = try MetalContext.shared.requireDevice()
    guard let commandBuffer = try MetalContext.shared.requireQueue().makeCommandBuffer() else {
      throw MetalKitError.gpu("Failed to create a command buffer.")
    }
    return (device, commandBuffer)
  }

  static let passHandlers: [String: Handler] = [
    "submitPasses": .async { args, reply in
      let passes = try args.next([PassRecord].self)
      let options = try args.optional(SubmitOptionsRecord.self)
      guard !passes.isEmpty, passes.count <= 1024 else {
        throw MetalKitError.invalidArgument("submitPasses needs between 1 and 1024 passes.")
      }
      let (device, commandBuffer) = try makeCommandBuffer()
      let timer = options?.profile == true ? try PassTimer(device: device, passCount: passes.count) : nil
      let encoder = PassEncoder(device: device, commandBuffer: commandBuffer, timer: timer)
      let encoders = try passes.enumerated().map { try encoder.prepare($1, index: $0) }
      let events = MetalStore.shared.events
      let waits = try (options?.waitFor ?? []).map { (try events.get($0.eventId), $0.value) }
      let signals = try (options?.signal ?? []).map { (try events.get($0.eventId), $0.value) }
      for (event, value) in waits { commandBuffer.encodeWaitForEvent(event, value: value) }
      for encode in encoders { try encode() }
      for (event, value) in signals { commandBuffer.encodeSignalEvent(event, value: value) }
      commit(commandBuffer, what: "Submission", reply: reply) { gpuTime, cpuTime in
        let times = timer?.resolve(count: passes.count) ?? Array(repeating: nil, count: passes.count)
        return SubmitResult(
          gpuTimeMs: Nullable(gpuTime), cpuTimeMs: cpuTime,
          passes: zip(passes, times).map { PassTiming(type: $0.type, label: $0.label, gpuTimeMs: Nullable($1)) })
      }
    },
    "dispatchComputeBatch": .async { args, reply in
      let steps = try args.next([ComputeStepSpec].self)
      guard !steps.isEmpty else {
        throw MetalKitError.invalidArgument("dispatchComputeBatch needs at least one step.")
      }
      let (device, commandBuffer) = try makeCommandBuffer()
      let (encode, count) = try PassEncoder(device: device, commandBuffer: commandBuffer)
        .prepareCompute(steps, concurrent: false, label: nil, index: 0)
      try encode()
      commit(commandBuffer, what: "Compute batch", reply: reply) { gpuTime, cpuTime in
        if let gpuTime { PerformanceStats.shared.recordCompute(gpuTimeMs: gpuTime) }
        return BatchResult(gpuTimeMs: Nullable(gpuTime), cpuTimeMs: cpuTime, dispatchCount: count)
      }
    },
    "createIndirectCommandBuffer": .work { args in
      let entry = try IndirectCommands.make(try args.next())
      return IdResult(id: MetalStore.shared.indirectCommandBuffers.insert(entry, owner: args.owner))
    },
    "releaseIndirectCommandBuffer": release(\.indirectCommandBuffers),
  ]
}
