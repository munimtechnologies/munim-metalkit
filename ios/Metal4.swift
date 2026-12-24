import Foundation
import Metal
import QuartzCore

// Metal 4 (iOS 26, Apple A14 / M1 and newer): the MTL4 compiler, tensors, and compute and machine
// learning work on an MTL4CommandQueue. The Simulator SDK of Xcode 26 has no Metal 4 symbols, so
// everything here is compiled for devices only and rejects with ERR_UNSUPPORTED elsewhere.

struct TensorRecord: Decodable {
  /// Innermost dimension first, like `MTLTensorExtents`.
  var dimensions: [Int]
  var dataType: String?
  var usage: StringList?
  var data: BinaryArg?
  /// Place the tensor in an existing buffer instead of allocating.
  var bufferId: String?
  var bufferOffset: Int?
  var strides: [Int]?
}

struct TensorSliceRecord: Decodable {
  var origin: [Int]?
  var dimensions: [Int]?
}

struct TensorResult: Encodable {
  let id: String
  let dimensions: [Int]
  let dataType: String
  /// Bytes of the tightly packed contents.
  let byteLength: Int
}

struct MachineLearningPipelineRecord: Decodable {
  var libraryId: String
  var functionName: String
  /// Buffer index -> dimensions, for networks with flexible input sizes.
  var inputDimensions: [String: [Int]]?
}

struct MachineLearningPipelineResult: Encodable {
  struct Binding: Encodable {
    let name: String
    let index: Int
    let dimensions: [Int]?
  }
  let id: String
  let intermediatesHeapSize: Int
  let bindings: [Binding]
}

struct Metal4StepRecord: Decodable {
  struct Fields: Decodable {
    var pipelineId: String?
    var machineLearningPipelineId: String?
    var threads: SizeRecord?
    var threadgroups: SizeRecord?
    var threadsPerThreadgroup: SizeRecord?
    var threadgroupMemoryLengths: [Int]?
    var repeatCount: Int?
  }
  let fields: Fields
  let bindings: BindingsRecord

  init(from decoder: Decoder) throws {
    fields = try Fields(from: decoder)
    bindings = try BindingsRecord(from: decoder)
  }
}

enum Metal4 {
  static func isRequested(_ compiler: String?) throws -> Bool {
    switch compiler {
    case nil, "default": return false
    case "metal4": return true
    case let other?: throw MetalKitError.invalidArgument("Unknown compiler '\(other)'.")
    }
  }

  static func unavailable() -> MetalKitException {
    #if targetEnvironment(simulator)
    return MetalKitError.unsupported("Metal 4 is not available in the Simulator.")
    #else
    return MetalKitError.unsupported("Metal 4 needs iOS 26 or newer, an Apple A14 / M1 GPU or newer, and the iOS 26 SDK.")
    #endif
  }

  /// Bits per element; 4-bit and 2-bit types are packed.
  private static let dataTypes: [(name: String, raw: Int, bits: Int)] = [
    ("Float32", 3, 32), ("Float16", 16, 16), ("BFloat16", 121, 16), ("Int8", 45, 8), ("UInt8", 49, 8),
    ("Int16", 37, 16), ("UInt16", 41, 16), ("Int32", 29, 32), ("UInt32", 33, 32), ("Int4", 143, 4), ("UInt4", 144, 4),
  ]

  #if compiler(>=6.2) && !targetEnvironment(simulator)
  @available(iOS 26, tvOS 26, macOS 26, *)
  final class Context: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTL4CommandQueue
    let compiler: MTL4Compiler

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: Context?

    private init(device: MTLDevice, queue: MTL4CommandQueue, compiler: MTL4Compiler) {
      self.device = device
      self.queue = queue
      self.compiler = compiler
    }

    static func shared() throws -> Context {
      let device = try MetalContext.shared.requireDevice()
      return try lock.withLock {
        if let cached { return cached }
        guard device.supportsFamily(.metal4), let queue = device.makeMTL4CommandQueue() else { throw unavailable() }
        do {
          let made = Context(
            device: device, queue: queue, compiler: try device.makeCompiler(descriptor: MTL4CompilerDescriptor()))
          cached = made
          return made
        } catch {
          throw MetalKitError.gpu("Failed to create the Metal 4 compiler: \(error.localizedDescription)")
        }
      }
    }
  }

  @available(iOS 26, tvOS 26, macOS 26, *)
  private static func extents(_ values: [Int], _ name: String) throws -> MTLTensorExtents {
    guard !values.isEmpty, values.count <= 16, values.allSatisfy({ $0 >= 0 }), let extents = MTLTensorExtents(values) else {
      throw MetalKitError.invalidArgument("\(name) needs between 1 and 16 non-negative integers.")
    }
    return extents
  }

  /// Strides of tightly packed data: 1, d0, d0*d1, ...
  private static func packedStrides(_ dimensions: [Int]) -> [Int] {
    var strides = [1]
    for size in dimensions.dropLast() { strides.append(strides.last! * size) }
    return strides
  }

  @available(iOS 26, tvOS 26, macOS 26, *)
  private static func bits(_ type: MTLTensorDataType) -> Int {
    return dataTypes.first { $0.raw == type.rawValue }?.bits ?? 32
  }

  private static func byteLength(_ dimensions: [Int], bits: Int) -> Int {
    return (dimensions.reduce(1, *) * bits + 7) / 8
  }

  @available(iOS 26, tvOS 26, macOS 26, *)
  static func tensor(_ id: String) throws -> MTLTensor {
    guard let tensor = try MetalStore.shared.tensors.get(id) as? MTLTensor else {
      throw MetalKitError.notFound(kind: "tensor", id: id)
    }
    return tensor
  }

  @available(iOS 26, tvOS 26, macOS 26, *)
  private static func slice(_ record: TensorSliceRecord?, of tensor: MTLTensor) throws -> (origin: [Int], size: [Int], bytes: Int) {
    let full = tensor.dimensions.extents
    let origin = record?.origin ?? full.map { _ in 0 }
    let size = record?.dimensions ?? zip(full, origin).map { $0 - $1 }
    guard origin.count == full.count, size.count == full.count,
      zip(full, zip(origin, size)).allSatisfy({ $1.0 >= 0 && $1.1 > 0 && $1.0 + $1.1 <= $0 })
    else {
      throw MetalKitError.invalidArgument("The slice is outside the tensor's dimensions \(full).")
    }
    return (origin, size, byteLength(size, bits: bits(tensor.dataType)))
  }

  @available(iOS 26, tvOS 26, macOS 26, *)
  private static func write(_ data: Data, to tensor: MTLTensor, slice record: TensorSliceRecord?) throws {
    guard tensor.storageMode != .private else {
      throw MetalKitError.invalidArgument("Tensors in Private memory cannot be written from the CPU.")
    }
    let (origin, size, bytes) = try slice(record, of: tensor)
    guard data.count == bytes else {
      throw MetalKitError.invalidArgument("The tensor slice needs \(bytes) bytes, got \(data.count).")
    }
    let (originExtents, sizeExtents) = (try extents(origin, "origin"), try extents(size, "dimensions"))
    let strides = try extents(packedStrides(size), "strides")
    data.withUnsafeBytes {
      tensor.replace(
        sliceOrigin: originExtents, sliceDimensions: sizeExtents, withBytes: $0.baseAddress!, strides: strides)
    }
  }

  @available(iOS 26, tvOS 26, macOS 26, *)
  static func makeTensor(_ record: TensorRecord, owner: ObjectIdentifier) throws -> TensorResult {
    let device = try Context.shared().device
    let name = record.dataType ?? "Float32"
    guard let type = dataTypes.first(where: { $0.name == name }), let dataType = MTLTensorDataType(rawValue: type.raw) else {
      throw MetalKitError.invalidArgument("Unknown tensor data type '\(name)'.")
    }
    guard record.dimensions.allSatisfy({ $0 > 0 }) else {
      throw MetalKitError.invalidArgument("Tensor dimensions must be greater than 0.")
    }
    let descriptor = MTLTensorDescriptor()
    descriptor.dimensions = try extents(record.dimensions, "dimensions")
    descriptor.dataType = dataType
    var usage: MTLTensorUsage = []
    for name in record.usage?.values ?? ["Compute"] {
      switch name {
      case "Compute": usage.insert(.compute)
      case "Render": usage.insert(.render)
      case "MachineLearning": usage.insert(.machineLearning)
      default: throw MetalKitError.invalidArgument("Unknown tensor usage '\(name)'.")
      }
    }
    descriptor.usage = usage
    descriptor.storageMode = .shared
    let tensor: MTLTensor
    do {
      if let id = record.bufferId {
        let buffer = try MetalStore.shared.buffers.get(id)
        let offset = record.bufferOffset ?? 0
        let strides = record.strides ?? packedStrides(record.dimensions)
        guard strides.count == record.dimensions.count else {
          throw MetalKitError.invalidArgument("strides must have one entry per dimension.")
        }
        descriptor.strides = try extents(strides, "strides")
        descriptor.resourceOptions = buffer.resourceOptions
        let last = zip(record.dimensions, strides).reduce(0) { $0 + ($1.0 - 1) * $1.1 } + 1
        try checkRange(offset, (last * type.bits + 7) / 8, in: buffer.length, "Tensor")
        tensor = try buffer.makeTensor(descriptor: descriptor, offset: offset)
      } else {
        tensor = try device.makeTensor(descriptor: descriptor)
      }
    } catch let error as MetalKitException {
      throw error
    } catch {
      throw MetalKitError.unsupported("Metal could not create the tensor: \(error.localizedDescription)")
    }
    if let data = record.data?.data { try write(data, to: tensor, slice: nil) }
    return TensorResult(
      id: MetalStore.shared.tensors.insert(tensor, owner: owner), dimensions: record.dimensions, dataType: name,
      byteLength: byteLength(record.dimensions, bits: type.bits))
  }

  @available(iOS 26, tvOS 26, macOS 26, *)
  static func read(_ tensor: MTLTensor, slice record: TensorSliceRecord?) throws -> Data {
    guard tensor.storageMode != .private else {
      throw MetalKitError.invalidArgument("Tensors in Private memory cannot be read by the CPU.")
    }
    let (origin, size, bytes) = try slice(record, of: tensor)
    let (originExtents, sizeExtents) = (try extents(origin, "origin"), try extents(size, "dimensions"))
    let strides = try extents(packedStrides(size), "strides")
    var data = Data(count: bytes)
    data.withUnsafeMutableBytes {
      tensor.getBytes($0.baseAddress!, strides: strides, sliceOrigin: originExtents, sliceDimensions: sizeExtents)
    }
    return data
  }

  @available(iOS 26, tvOS 26, macOS 26, *)
  static func makeMachineLearningPipeline(
    _ record: MachineLearningPipelineRecord, owner: ObjectIdentifier
  ) throws -> MachineLearningPipelineResult {
    let context = try Context.shared()
    let function = MTL4LibraryFunctionDescriptor()
    function.library = try MetalStore.shared.libraries.get(record.libraryId)
    function.name = record.functionName
    guard function.library!.functionNames.contains(record.functionName) else {
      throw MetalKitError.invalidArgument("Function '\(record.functionName)' not found in library.")
    }
    let descriptor = MTL4MachineLearningPipelineDescriptor()
    descriptor.machineLearningFunctionDescriptor = function
    for (key, dimensions) in record.inputDimensions ?? [:] {
      guard let index = Int(key) else { throw MetalKitError.invalidArgument("inputDimensions keys must be buffer indices.") }
      descriptor.setInputDimensions(try extents(dimensions, "inputDimensions[\(key)]"), bufferIndex: index)
    }
    let pipeline: MTL4MachineLearningPipelineState
    do {
      pipeline = try context.compiler.makeMachineLearningPipelineState(descriptor: descriptor)
    } catch {
      throw MetalKitError.gpu("Failed to create the machine learning pipeline: \(error.localizedDescription)")
    }
    return MachineLearningPipelineResult(
      id: MetalStore.shared.machineLearningPipelines.insert(pipeline, owner: owner),
      intermediatesHeapSize: pipeline.intermediatesHeapSize,
      bindings: (pipeline.reflection?.bindings ?? []).map {
        .init(name: $0.name, index: $0.index, dimensions: ($0 as? MTLTensorBinding)?.dimensions?.extents)
      })
  }

  @available(iOS 26, tvOS 26, macOS 26, *)
  static func submit(_ steps: [Metal4StepRecord], reply: @escaping InvokeReply) throws {
    guard !steps.isEmpty else {
      throw MetalKitError.invalidArgument("dispatchMetal4 needs at least one step.")
    }
    let context = try Context.shared()
    let device = context.device
    let store = MetalStore.shared
    guard let commandBuffer = device.makeCommandBuffer(), let allocator = device.makeCommandAllocator() else {
      throw MetalKitError.gpu("Failed to create a Metal 4 command buffer.")
    }
    let residency = try device.makeResidencySet(descriptor: MTLResidencySetDescriptor())
    var keepAlive: [AnyObject] = [allocator, commandBuffer as AnyObject, residency]

    enum Work {
      case compute(MTLComputePipelineState, grid: MTLSize, group: MTLSize, exact: Bool, memory: [Int], count: Int)
      case machineLearning(MTL4MachineLearningPipelineState, MTLHeap)
    }

    // Metal 4 has no implicit residency or hazard tracking: every resource goes into the residency
    // set, and a barrier separates the steps so each one sees the previous one's writes.
    let prepared = try steps.map { step -> (Work, MTL4ArgumentTable) in
      let descriptor = MTL4ArgumentTableDescriptor()
      descriptor.maxBufferBindCount = 31
      descriptor.maxTextureBindCount = max(1, step.bindings.textures?.count ?? 0)
      descriptor.maxSamplerStateBindCount = max(1, min(16, step.bindings.samplers?.count ?? 0))
      let table = try device.makeArgumentTable(descriptor: descriptor)
      keepAlive.append(table)

      // Tensors are bound at buffer indices too, but only exist on this path.
      var record = step.bindings
      for (index, id) in (record.buffers ?? []).enumerated() {
        guard let id, let tensor = store.tensors.find(id) as? MTLTensor else { continue }
        table.setResource(tensor.gpuResourceID, bufferIndex: index)
        residency.addAllocation(tensor)
        keepAlive.append(tensor)
        record.buffers![index] = nil
      }
      let bindings = try ResolvedBindings(record)
      for (index, slot) in bindings.buffers.enumerated() {
        switch slot {
        case .empty: break
        case .buffer(let buffer, let offset):
          table.setAddress(buffer.gpuAddress + UInt64(offset), index: index)
          residency.addAllocation(buffer)
          keepAlive.append(buffer)
        case .accelerationStructure(let structure):
          table.setResource(structure.gpuResourceID, bufferIndex: index)
          residency.addAllocation(structure)
          keepAlive.append(structure)
        }
      }
      for (index, texture) in bindings.textures.enumerated() {
        guard let texture else { continue }
        table.setTexture(texture.gpuResourceID, index: index)
        residency.addAllocation(texture)
        keepAlive.append(texture)
      }
      for (index, sampler) in bindings.samplers.enumerated() {
        guard let sampler else { continue }
        table.setSamplerState(sampler.gpuResourceID, index: index)
        keepAlive.append(sampler)
      }
      for resource in bindings.read + bindings.write {
        residency.addAllocation(resource)
        keepAlive.append(resource)
      }
      if let uniforms = bindings.uniforms {
        let buffer = uniforms.withUnsafeBytes {
          device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
        }
        guard let buffer else { throw MetalKitError.gpu("Failed to allocate the uniforms.") }
        table.setAddress(buffer.gpuAddress, index: uniformsIndex)
        residency.addAllocation(buffer)
        keepAlive.append(buffer)
      }

      let fields = step.fields
      if let id = fields.machineLearningPipelineId {
        guard let pipeline = try store.machineLearningPipelines.get(id) as? MTL4MachineLearningPipelineState else {
          throw MetalKitError.notFound(kind: "machine learning pipeline", id: id)
        }
        let heapDescriptor = MTLHeapDescriptor()
        heapDescriptor.type = .placement
        heapDescriptor.storageMode = .private
        heapDescriptor.size = max(pipeline.intermediatesHeapSize, 16384)
        guard let heap = device.makeHeap(descriptor: heapDescriptor) else {
          throw MetalKitError.gpu("Failed to allocate \(heapDescriptor.size) bytes for the network's intermediates.")
        }
        residency.addAllocation(heap)
        keepAlive += [pipeline as AnyObject, heap]
        return (.machineLearning(pipeline, heap), table)
      }
      guard let pipelineId = fields.pipelineId, (fields.threads == nil) != (fields.threadgroups == nil) else {
        throw MetalKitError.invalidArgument(
          "Each step needs a machineLearningPipelineId, or a pipelineId with one of 'threads' or 'threadgroups'.")
      }
      let pipeline = try store.computePipelines.get(pipelineId)
      keepAlive.append(pipeline)
      let threads = try fields.threads?.checked("threads")
      let count = fields.repeatCount ?? 1
      guard count >= 1, count <= 100_000 else {
        throw MetalKitError.invalidArgument("repeatCount must be between 1 and 100000.")
      }
      for length in fields.threadgroupMemoryLengths ?? [] where length <= 0 || length % 16 != 0 {
        throw MetalKitError.invalidArgument("threadgroupMemoryLengths must be positive multiples of 16.")
      }
      let grid = try threads ?? fields.threadgroups!.checked("threadgroups")
      let group = try threadgroup(fields.threadsPerThreadgroup, pipeline: pipeline, grid: threads)
      return (
        .compute(
          pipeline, grid: grid, group: group, exact: threads != nil, memory: fields.threadgroupMemoryLengths ?? [],
          count: count), table
      )
    }
    residency.commit()

    commandBuffer.beginCommandBuffer(allocator: allocator)
    commandBuffer.useResidencySet(residency)
    var compute: MTL4ComputeCommandEncoder?
    var isFirst = true
    for (work, table) in prepared {
      switch work {
      case .compute(let pipeline, let grid, let group, let exact, let memory, let count):
        if compute == nil {
          guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
            commandBuffer.endCommandBuffer()
            throw MetalKitError.gpu("Failed to create a Metal 4 compute encoder.")
          }
          compute = encoder
          if !isFirst {
            encoder.barrier(afterQueueStages: .all, beforeStages: .dispatch, visibilityOptions: .device)
          }
        } else {
          compute!.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch, visibilityOptions: .device)
        }
        let encoder = compute!
        encoder.setComputePipelineState(pipeline)
        encoder.setArgumentTable(table)
        for (index, length) in memory.enumerated() { encoder.setThreadgroupMemoryLength(length, index: index) }
        for iteration in 0..<count {
          if iteration > 0 {
            encoder.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch, visibilityOptions: .device)
          }
          if exact {
            encoder.dispatchThreads(threadsPerGrid: grid, threadsPerThreadgroup: group)
          } else {
            encoder.dispatchThreadgroups(threadgroupsPerGrid: grid, threadsPerThreadgroup: group)
          }
        }
      case .machineLearning(let pipeline, let heap):
        compute?.endEncoding()
        compute = nil
        guard let encoder = commandBuffer.makeMachineLearningCommandEncoder() else {
          commandBuffer.endCommandBuffer()
          throw MetalKitError.gpu("Failed to create a machine learning encoder.")
        }
        if !isFirst {
          encoder.barrier(afterQueueStages: .all, beforeStages: .machineLearning, visibilityOptions: .device)
        }
        encoder.setPipelineState(pipeline)
        encoder.setArgumentTable(table)
        encoder.dispatchNetwork(intermediatesHeap: heap)
        encoder.endEncoding()
      }
      isFirst = false
    }
    compute?.endEncoding()
    commandBuffer.endCommandBuffer()

    let start = CACurrentMediaTime()
    let options = MTL4CommitOptions()
    let retained = UncheckedSendable(keepAlive)
    let answer = UncheckedSendable(reply)
    let count = prepared.reduce(0) { total, item in
      if case .compute(_, _, _, _, _, let count) = item.0 { return total + count }
      return total + 1
    }
    options.addFeedbackHandler { feedback in
      // Metal 4 command buffers do not retain what they use.
      withExtendedLifetime(retained) {}
      if let error = feedback.error {
        answer.value(.failure(MetalKitError.gpu("Metal 4 dispatch failed: \(error.localizedDescription)")))
        return
      }
      let gpuTime = (feedback.gpuEndTime - feedback.gpuStartTime) * 1000
      answer.value(
        .success(
          BatchResult(
            gpuTimeMs: Nullable(gpuTime >= 0 ? gpuTime : nil), cpuTimeMs: (CACurrentMediaTime() - start) * 1000,
            dispatchCount: count)))
    }
    context.queue.commit([commandBuffer], options: options)
  }
  #endif

  // MARK: Compiler

  static func makeLibrary(source: String, options: MTLCompileOptions?) throws -> MTLLibrary {
    #if compiler(>=6.2) && !targetEnvironment(simulator)
    if #available(iOS 26, tvOS 26, macOS 26, *) {
      let descriptor = MTL4LibraryDescriptor()
      descriptor.source = source
      descriptor.options = options
      return try Context.shared().compiler.makeLibrary(descriptor: descriptor)
    }
    #endif
    throw unavailable()
  }

  static func makeComputePipeline(
    library: MTLLibrary, functionName: String, options: ComputePipelineOptionsRecord?
  ) throws -> MTLComputePipelineState {
    #if compiler(>=6.2) && !targetEnvironment(simulator)
    if #available(iOS 26, tvOS 26, macOS 26, *) {
      let context = try Context.shared()
      guard library.functionNames.contains(functionName) else {
        throw MetalKitError.invalidArgument(
          "Function '\(functionName)' not found in library. Available: \(library.functionNames.joined(separator: ", ")).")
      }
      guard options?.binaryArchiveId == nil else {
        throw MetalKitError.unsupported("Binary archives cannot be combined with compiler: 'metal4'.")
      }
      let function = MTL4LibraryFunctionDescriptor()
      function.library = library
      function.name = functionName
      let descriptor = MTL4ComputePipelineDescriptor()
      if let label = options?.label { descriptor.label = label }
      descriptor.computeFunctionDescriptor = function
      if let constants = options?.constants, !constants.isEmpty {
        let specialized = MTL4SpecializedFunctionDescriptor()
        specialized.functionDescriptor = function
        specialized.constantValues = try PipelineFactory.constantValues(
          constants, function: functionName, library: library)
        descriptor.computeFunctionDescriptor = specialized
      }
      descriptor.supportIndirectCommandBuffers = options?.supportIndirectCommandBuffers == true ? .enabled : .disabled
      descriptor.threadGroupSizeIsMultipleOfThreadExecutionWidth =
        options?.threadGroupSizeIsMultipleOfThreadExecutionWidth ?? false
      if let limit = options?.maxTotalThreadsPerThreadgroup { descriptor.maxTotalThreadsPerThreadgroup = limit }
      do {
        return try context.compiler.makeComputePipelineState(descriptor: descriptor)
      } catch {
        throw MetalKitError.gpu("Failed to create compute pipeline: \(error.localizedDescription)")
      }
    }
    #endif
    throw unavailable()
  }
}

// MARK: - Handlers

extension ExtendedAPI {
  static let metal4Handlers: [String: Handler] = [
    "createTensor": .work { args in
      #if compiler(>=6.2) && !targetEnvironment(simulator)
      if #available(iOS 26, tvOS 26, macOS 26, *) {
        return try Metal4.makeTensor(try args.next(), owner: args.owner)
      }
      #endif
      throw Metal4.unavailable()
    },
    "updateTensor": .work { args in
      #if compiler(>=6.2) && !targetEnvironment(simulator)
      if #available(iOS 26, tvOS 26, macOS 26, *) {
        let tensor = try Metal4.tensor(try args.next(String.self))
        try Metal4.update(tensor, data: try args.next(BinaryArg.self).data, slice: try args.optional())
        return NoResult()
      }
      #endif
      throw Metal4.unavailable()
    },
    "releaseTensor": release(\.tensors),
    "createMachineLearningPipelineState": .work { args in
      #if compiler(>=6.2) && !targetEnvironment(simulator)
      if #available(iOS 26, tvOS 26, macOS 26, *) {
        return try Metal4.makeMachineLearningPipeline(try args.next(), owner: args.owner)
      }
      #endif
      throw Metal4.unavailable()
    },
    "releaseMachineLearningPipelineState": release(\.machineLearningPipelines),
    "dispatchMetal4": .async { args, reply in
      #if compiler(>=6.2) && !targetEnvironment(simulator)
      if #available(iOS 26, tvOS 26, macOS 26, *) {
        try Metal4.submit(try args.next([Metal4StepRecord].self), reply: reply)
        return
      }
      #endif
      throw Metal4.unavailable()
    },
  ]

  static let metal4BytesHandlers: [String: BytesHandler] = [
    "readTensor": .work { args in
      #if compiler(>=6.2) && !targetEnvironment(simulator)
      if #available(iOS 26, tvOS 26, macOS 26, *) {
        return try Metal4.read(try Metal4.tensor(try args.next(String.self)), slice: try args.optional())
      }
      #endif
      throw Metal4.unavailable()
    }
  ]
}

#if compiler(>=6.2) && !targetEnvironment(simulator)
@available(iOS 26, tvOS 26, macOS 26, *)
extension Metal4 {
  static func update(_ tensor: MTLTensor, data: Data, slice: TensorSliceRecord?) throws {
    try write(data, to: tensor, slice: slice)
  }
}
#endif
