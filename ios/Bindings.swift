import Foundation
import Metal

/// Resources a compute step, draw or indirect command binds, as sent by JavaScript.
/// `buffers[i]` goes to `[[buffer(i)]]` (a buffer, argument buffer or acceleration structure id;
/// `null` leaves the slot alone), `textures[i]` to `[[texture(i)]]`, `samplers[i]` to
/// `[[sampler(i)]]` and `uniforms` (raw bytes) to `[[buffer(29)]]`, in every shader stage.
struct BindingsRecord: Decodable {
  var buffers: [String?]?
  var bufferOffsets: [Int]?
  var textures: [String?]?
  var samplers: [String?]?
  var uniforms: BinaryArg?
}

/// Resolved bindings. Resources that shaders reach only through a pointer (argument buffers,
/// instanced acceleration structures) are listed in `read` / `write` so encoders can declare them.
struct ResolvedBindings {
  enum Slot {
    case empty
    case buffer(MTLBuffer, Int)
    case accelerationStructure(MTLAccelerationStructure)
  }

  var buffers: [Slot] = []
  var textures: [MTLTexture?] = []
  var samplers: [MTLSamplerState?] = []
  var uniforms: Data?
  var read: [MTLResource] = []
  var write: [MTLResource] = []

  init(_ record: BindingsRecord, store: MetalStore = .shared) throws {
    let ids = record.buffers ?? []
    guard ids.count <= maxViewBuffers else {
      throw MetalKitError.invalidArgument("At most \(maxViewBuffers) buffers can be bound.")
    }
    guard (record.textures?.count ?? 0) <= maxViewTextures else {
      throw MetalKitError.invalidArgument("At most \(maxViewTextures) textures can be bound.")
    }
    guard (record.samplers?.count ?? 0) <= 16 else {
      throw MetalKitError.invalidArgument("At most 16 samplers can be bound.")
    }
    for (index, id) in ids.enumerated() {
      guard let id else {
        buffers.append(.empty)
        continue
      }
      if let structure = store.accelerationStructures.find(id) {
        buffers.append(.accelerationStructure(structure.structure))
        read += structure.children
        continue
      }
      let buffer = try store.buffers.get(id)
      let offset = record.bufferOffsets.flatMap { index < $0.count ? $0[index] : nil } ?? 0
      try checkRange(offset, 1, in: buffer.length, "bufferOffsets[\(index)]")
      buffers.append(.buffer(buffer, offset))
      if let nested = store.argumentBuffers.find(id) {
        read += nested.read
        write += nested.write
      }
    }
    textures = try (record.textures ?? []).map { try $0.map { try store.textures.get($0) } }
    samplers = try (record.samplers ?? []).map { try $0.map { try store.samplers.get($0) } }
    uniforms = record.uniforms?.data
    if let uniforms, uniforms.isEmpty { self.uniforms = nil }
  }

  /// `setBytes` takes at most 4 KB; larger uniforms travel in a buffer.
  private func uniformBuffer(_ device: MTLDevice, _ data: Data) -> MTLBuffer? {
    return data.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
  }

  func bind(to encoder: MTLComputeCommandEncoder) {
    for (index, slot) in buffers.enumerated() {
      switch slot {
      case .empty: break
      case .buffer(let buffer, let offset): encoder.setBuffer(buffer, offset: offset, index: index)
      case .accelerationStructure(let structure): encoder.setAccelerationStructure(structure, bufferIndex: index)
      }
    }
    for (index, texture) in textures.enumerated() where texture != nil { encoder.setTexture(texture, index: index) }
    for (index, sampler) in samplers.enumerated() where sampler != nil { encoder.setSamplerState(sampler, index: index) }
    if let uniforms {
      if uniforms.count <= 4096 {
        uniforms.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: uniformsIndex) }
      } else {
        encoder.setBuffer(uniformBuffer(encoder.device, uniforms), offset: 0, index: uniformsIndex)
      }
    }
    if !read.isEmpty { encoder.useResources(read, usage: .read) }
    if !write.isEmpty { encoder.useResources(write, usage: [.read, .write]) }
  }

  func bind(to encoder: MTLRenderCommandEncoder, mesh: Bool) {
    for (index, slot) in buffers.enumerated() {
      switch slot {
      case .empty: break
      case .buffer(let buffer, let offset):
        if mesh {
          encoder.setObjectBuffer(buffer, offset: offset, index: index)
          encoder.setMeshBuffer(buffer, offset: offset, index: index)
        } else {
          encoder.setVertexBuffer(buffer, offset: offset, index: index)
        }
        encoder.setFragmentBuffer(buffer, offset: offset, index: index)
      case .accelerationStructure(let structure):
        if !mesh { encoder.setVertexAccelerationStructure(structure, bufferIndex: index) }
        encoder.setFragmentAccelerationStructure(structure, bufferIndex: index)
      }
    }
    for (index, texture) in textures.enumerated() where texture != nil {
      if mesh {
        encoder.setObjectTexture(texture, index: index)
        encoder.setMeshTexture(texture, index: index)
      } else {
        encoder.setVertexTexture(texture, index: index)
      }
      encoder.setFragmentTexture(texture, index: index)
    }
    for (index, sampler) in samplers.enumerated() where sampler != nil {
      if mesh {
        encoder.setObjectSamplerState(sampler, index: index)
        encoder.setMeshSamplerState(sampler, index: index)
      } else {
        encoder.setVertexSamplerState(sampler, index: index)
      }
      encoder.setFragmentSamplerState(sampler, index: index)
    }
    if let uniforms { bindUniforms(uniforms, to: encoder, mesh: mesh) }
    let stages: MTLRenderStages = mesh ? [.object, .mesh, .fragment] : [.vertex, .fragment]
    if !read.isEmpty { encoder.useResources(read, usage: .read, stages: stages) }
    if !write.isEmpty { encoder.useResources(write, usage: [.read, .write], stages: stages) }
  }

  private func bindUniforms(_ data: Data, to encoder: MTLRenderCommandEncoder, mesh: Bool) {
    if data.count > 4096 {
      let buffer = uniformBuffer(encoder.device, data)
      if mesh {
        encoder.setObjectBuffer(buffer, offset: 0, index: uniformsIndex)
        encoder.setMeshBuffer(buffer, offset: 0, index: uniformsIndex)
      } else {
        encoder.setVertexBuffer(buffer, offset: 0, index: uniformsIndex)
      }
      encoder.setFragmentBuffer(buffer, offset: 0, index: uniformsIndex)
      return
    }
    data.withUnsafeBytes { raw in
      let base = raw.baseAddress!
      if mesh {
        encoder.setObjectBytes(base, length: raw.count, index: uniformsIndex)
        encoder.setMeshBytes(base, length: raw.count, index: uniformsIndex)
      } else {
        encoder.setVertexBytes(base, length: raw.count, index: uniformsIndex)
      }
      encoder.setFragmentBytes(base, length: raw.count, index: uniformsIndex)
    }
  }
}

// MARK: - Indirect command buffers

struct IndirectCommandRecord: Decodable {
  var pipelineId: String
  var buffers: [String?]?
  var bufferOffsets: [Int]?
  // Compute
  var threadgroups: SizeRecord?
  var threads: SizeRecord?
  var threadsPerThreadgroup: SizeRecord?
  /// Wait for the commands before this one (compute). Defaults to true.
  var barrier: Bool?
  // Render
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
}

struct IndirectCommandBufferRecord: Decodable {
  /// `"Compute"` or `"Render"`.
  var type: String
  var commands: [IndirectCommandRecord]?
  /// Capacity; defaults to the number of commands. More room lets a kernel encode the rest.
  var maxCommandCount: Int?
  var maxBufferBindCount: Int?
}

struct IndirectCommandBufferEntry {
  let buffer: MTLIndirectCommandBuffer
  let isCompute: Bool
  /// Everything the commands touch; declared when the buffer is executed.
  let resources: [MTLResource]
  /// Pipelines are referenced, not retained, by the encoded commands.
  let pipelines: [AnyObject]
  let renderPipelines: [RenderPipelineEntry]
}

extension MetalParsing {
  static func indexType(_ name: String?) throws -> (MTLIndexType, Int) {
    switch name {
    case nil, "UInt32": return (.uint32, 4)
    case "UInt16": return (.uint16, 2)
    case let other?: throw MetalKitError.invalidArgument("Unknown index type '\(other)'.")
    }
  }
}

enum IndirectCommands {
  static func make(_ record: IndirectCommandBufferRecord) throws -> IndirectCommandBufferEntry {
    let store = MetalStore.shared
    let device = try MetalContext.shared.requireDevice()
    let commands = record.commands ?? []
    let count = max(record.maxCommandCount ?? commands.count, commands.count)
    guard count > 0, count <= 16384 else {
      throw MetalKitError.invalidArgument("An indirect command buffer holds between 1 and 16384 commands.")
    }
    let isCompute: Bool
    switch record.type {
    case "Compute": isCompute = true
    case "Render": isCompute = false
    default: throw MetalKitError.invalidArgument("Indirect command buffer type must be 'Compute' or 'Render'.")
    }
    let bindCount = max(record.maxBufferBindCount ?? 0, commands.map { $0.buffers?.count ?? 0 }.max() ?? 0)
    guard bindCount <= 31 else { throw MetalKitError.invalidArgument("At most 31 buffers can be bound.") }
    let descriptor = MTLIndirectCommandBufferDescriptor()
    descriptor.inheritPipelineState = false
    descriptor.inheritBuffers = false
    if isCompute {
      descriptor.commandTypes = [.concurrentDispatch, .concurrentDispatchThreads]
      descriptor.maxKernelBufferBindCount = bindCount
    } else {
      descriptor.commandTypes = [.draw, .drawIndexed]
      descriptor.maxVertexBufferBindCount = bindCount
      descriptor.maxFragmentBufferBindCount = bindCount
    }
    guard let buffer = device.makeIndirectCommandBuffer(descriptor: descriptor, maxCommandCount: count, options: []) else {
      throw MetalKitError.gpu("Failed to create the indirect command buffer.")
    }
    buffer.reset(0..<count)

    var resources: [MTLResource] = []
    var pipelines: [AnyObject] = []
    var renderPipelines: [RenderPipelineEntry] = []
    for (index, command) in commands.enumerated() {
      let bound = try ResolvedBindings(BindingsRecord(buffers: command.buffers, bufferOffsets: command.bufferOffsets))
      resources += bound.read + bound.write
      let slots = try bound.buffers.enumerated().compactMap { slot, value -> (Int, MTLBuffer, Int)? in
        switch value {
        case .empty: return nil
        case .buffer(let buffer, let offset):
          resources.append(buffer)
          return (slot, buffer, offset)
        case .accelerationStructure:
          throw MetalKitError.unsupported(
            "Indirect commands cannot bind an acceleration structure directly; put it in an argument buffer.")
        }
      }
      if isCompute {
        let pipeline = try store.computePipelines.get(command.pipelineId)
        guard pipeline.supportIndirectCommandBuffers else {
          throw MetalKitError.invalidArgument(
            "The compute pipeline must be created with supportIndirectCommandBuffers: true.")
        }
        guard (command.threadgroups == nil) != (command.threads == nil) else {
          throw MetalKitError.invalidArgument("Each compute command needs exactly one of 'threadgroups' or 'threads'.")
        }
        pipelines.append(pipeline)
        let target = buffer.indirectComputeCommandAt(index)
        target.setComputePipelineState(pipeline)
        for (slot, buffer, offset) in slots { target.setKernelBuffer(buffer, offset: offset, at: slot) }
        if command.barrier ?? true { target.setBarrier() }
        if let threads = try command.threads?.checked("threads") {
          let group = try threadgroup(command.threadsPerThreadgroup, pipeline: pipeline, grid: threads)
          target.concurrentDispatchThreads(threads, threadsPerThreadgroup: group)
        } else if let groups = try command.threadgroups?.checked("threadgroups") {
          let group = try threadgroup(command.threadsPerThreadgroup, pipeline: pipeline, grid: nil)
          target.concurrentDispatchThreadgroups(groups, threadsPerThreadgroup: group)
        }
      } else {
        let pipeline = try store.renderPipelines.get(command.pipelineId)
        guard pipeline.supportsIndirectCommandBuffers, !pipeline.isMesh else {
          throw MetalKitError.invalidArgument(
            "The render pipeline must be a vertex pipeline created with supportIndirectCommandBuffers: true.")
        }
        renderPipelines.append(pipeline)
        let target = buffer.indirectRenderCommandAt(index)
        target.setRenderPipelineState(pipeline.state)
        for (slot, buffer, offset) in slots {
          target.setVertexBuffer(buffer, offset: offset, at: slot)
          target.setFragmentBuffer(buffer, offset: offset, at: slot)
        }
        let primitive = try MetalParsing.primitiveType(command.primitiveType)
        let instances = command.instanceCount ?? 1
        guard instances >= 0, command.baseInstance ?? 0 >= 0 else {
          throw MetalKitError.invalidArgument("instanceCount and baseInstance must not be negative.")
        }
        if let id = command.indexBufferId {
          let indices = try store.buffers.get(id)
          let (type, size) = try MetalParsing.indexType(command.indexType)
          let offset = command.indexBufferOffset ?? 0
          let indexCount = command.indexCount ?? (indices.length - offset) / size
          try checkRange(offset, indexCount * size, in: indices.length, "indexCount")
          resources.append(indices)
          target.drawIndexedPrimitives(
            primitive, indexCount: indexCount, indexType: type, indexBuffer: indices, indexBufferOffset: offset,
            instanceCount: instances, baseVertex: command.baseVertex ?? 0, baseInstance: command.baseInstance ?? 0)
        } else {
          let vertices = command.vertexCount ?? 3
          guard vertices >= 0, command.vertexStart ?? 0 >= 0 else {
            throw MetalKitError.invalidArgument("vertexStart and vertexCount must not be negative.")
          }
          target.drawPrimitives(
            primitive, vertexStart: command.vertexStart ?? 0, vertexCount: vertices, instanceCount: instances,
            baseInstance: command.baseInstance ?? 0)
        }
      }
    }
    return IndirectCommandBufferEntry(
      buffer: buffer, isCompute: isCompute, resources: resources, pipelines: pipelines, renderPipelines: renderPipelines)
  }
}

/// The threadgroup size to use: the caller's (validated), or a default that suits the dispatch.
func threadgroup(_ record: SizeRecord?, pipeline: MTLComputePipelineState, grid: MTLSize?) throws -> MTLSize {
  let limit = pipeline.maxTotalThreadsPerThreadgroup
  let group =
    record?.mtlSize
    ?? grid.map { defaultThreadsPerThreadgroup(pipeline, grid: $0) }
    ?? MTLSize(width: min(pipeline.threadExecutionWidth, limit), height: 1, depth: 1)
  let threads = group.width * group.height * group.depth
  guard group.width > 0, group.height > 0, group.depth > 0, threads <= limit else {
    throw MetalKitError.invalidArgument("threadsPerThreadgroup (\(threads) threads) must be between 1 and \(limit).")
  }
  return group
}
