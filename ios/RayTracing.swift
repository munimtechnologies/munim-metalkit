import Foundation
import Metal

// MARK: - Records

struct GeometryRecord: Decodable {
  /// `"Triangles"` (default) or `"BoundingBoxes"`.
  var type: String?
  // Triangles
  var vertexBufferId: String?
  var vertexBufferOffset: Int?
  var vertexStride: Int?
  var vertexCount: Int?
  var vertexFormat: String?
  var indexBufferId: String?
  var indexBufferOffset: Int?
  var indexType: String?
  var triangleCount: Int?
  // Bounding boxes
  var boundingBoxBufferId: String?
  var boundingBoxBufferOffset: Int?
  var boundingBoxStride: Int?
  var boundingBoxCount: Int?
  // Shared
  var opaque: Bool?
  var intersectionFunctionTableOffset: Int?
}

struct InstanceRecord: Decodable {
  var accelerationStructureId: String
  /// 12 numbers: a column-major 4x3 matrix (three basis columns, then the translation).
  var transform: [Float]?
  var mask: UInt32?
  var userId: UInt32?
  var opaque: Bool?
  var disableTriangleCulling: Bool?
  var frontFacingWinding: String?
  var intersectionFunctionTableOffset: UInt32?
}

struct AccelerationStructureRecord: Decodable {
  var geometries: [GeometryRecord]?
  var instances: [InstanceRecord]?
  /// Allow `refitAccelerationStructure`.
  var refittable: Bool?
  var preferFastBuild: Bool?
  /// Compact after building. Ignored for refittable structures.
  var compact: Bool?
}

struct AccelerationStructureEntry {
  let structure: MTLAccelerationStructure
  /// Structures an instanced one refers to; the GPU reaches them through it.
  let children: [MTLAccelerationStructure]
  let refittable: Bool
  let isInstanced: Bool
}

struct AccelerationStructureResult: Encodable {
  let id: String
  let type: String
  /// Bytes the finished structure uses.
  let size: Int
  /// Bytes before compaction.
  let builtSize: Int
}

// MARK: - Building

enum RayTracing {
  static func requireSupport() throws -> MTLDevice {
    let device = try MetalContext.shared.requireDevice()
    guard device.supportsRaytracing else {
      throw MetalKitError.unsupported("Ray tracing is not supported by \(device.name).")
    }
    return device
  }

  /// A Metal descriptor plus the structures it refers to.
  private static func descriptor(
    _ record: AccelerationStructureRecord, device: MTLDevice
  ) throws -> (MTLAccelerationStructureDescriptor, [MTLAccelerationStructure]) {
    var usage: MTLAccelerationStructureUsage = []
    if record.refittable == true { usage.insert(.refit) }
    if record.preferFastBuild == true { usage.insert(.preferFastBuild) }

    switch (record.geometries, record.instances) {
    case (let geometries?, nil):
      guard !geometries.isEmpty else { throw MetalKitError.invalidArgument("geometries must not be empty.") }
      let descriptor = MTLPrimitiveAccelerationStructureDescriptor()
      descriptor.geometryDescriptors = try geometries.enumerated().map { try geometry($1, index: $0) }
      descriptor.usage = usage
      return (descriptor, [])
    case (nil, let instances?):
      guard !instances.isEmpty else { throw MetalKitError.invalidArgument("instances must not be empty.") }
      return try instanced(instances, usage: usage, device: device)
    default:
      throw MetalKitError.invalidArgument("An acceleration structure needs either 'geometries' or 'instances'.")
    }
  }

  private static func geometry(_ record: GeometryRecord, index: Int) throws -> MTLAccelerationStructureGeometryDescriptor {
    let store = MetalStore.shared
    let what = "geometries[\(index)]"
    let result: MTLAccelerationStructureGeometryDescriptor
    switch record.type {
    case nil, "Triangles":
      guard let id = record.vertexBufferId else {
        throw MetalKitError.invalidArgument("\(what) needs a vertexBufferId.")
      }
      let vertices = try store.buffers.get(id)
      let (format, bytes) = try attributeFormat(record.vertexFormat)
      let stride = record.vertexStride ?? bytes
      let offset = record.vertexBufferOffset ?? 0
      guard stride >= bytes, stride % 4 == 0, offset % 4 == 0 else {
        throw MetalKitError.invalidArgument("\(what): vertexStride must be a multiple of 4 and at least \(bytes).")
      }
      try checkRange(offset, bytes, in: vertices.length, "\(what) vertices")
      let available = (vertices.length - offset - bytes) / stride + 1
      let vertexCount = record.vertexCount ?? available
      guard vertexCount >= 1, vertexCount <= available else {
        throw MetalKitError.invalidArgument("\(what): the vertex buffer holds \(available) vertices.")
      }
      let descriptor = MTLAccelerationStructureTriangleGeometryDescriptor()
      descriptor.vertexBuffer = vertices
      descriptor.vertexBufferOffset = offset
      descriptor.vertexStride = stride
      descriptor.vertexFormat = format
      if let indexId = record.indexBufferId {
        let indices = try store.buffers.get(indexId)
        let (type, size) = try MetalParsing.indexType(record.indexType)
        let indexOffset = record.indexBufferOffset ?? 0
        let count = record.triangleCount ?? max(0, indices.length - indexOffset) / (size * 3)
        guard count >= 1 else { throw MetalKitError.invalidArgument("\(what) has no triangles.") }
        try checkRange(indexOffset, count * size * 3, in: indices.length, "\(what) indices")
        try checkIndices(indices, offset: indexOffset, count: count * 3, type: type, vertexCount: vertexCount, what)
        descriptor.indexBuffer = indices
        descriptor.indexBufferOffset = indexOffset
        descriptor.indexType = type
        descriptor.triangleCount = count
      } else {
        let count = record.triangleCount ?? vertexCount / 3
        guard count >= 1, count * 3 <= vertexCount else {
          throw MetalKitError.invalidArgument("\(what): \(count) triangles need \(count * 3) vertices, got \(vertexCount).")
        }
        descriptor.triangleCount = count
      }
      result = descriptor
    case "BoundingBoxes":
      guard let id = record.boundingBoxBufferId else {
        throw MetalKitError.invalidArgument("\(what) needs a boundingBoxBufferId.")
      }
      let boxes = try store.buffers.get(id)
      let stride = record.boundingBoxStride ?? 24
      let offset = record.boundingBoxBufferOffset ?? 0
      guard stride >= 24, stride % 4 == 0, offset % 4 == 0 else {
        throw MetalKitError.invalidArgument("\(what): boundingBoxStride must be a multiple of 4 and at least 24.")
      }
      let count = record.boundingBoxCount ?? max(0, boxes.length - offset) / stride
      guard count >= 1 else { throw MetalKitError.invalidArgument("\(what) has no bounding boxes.") }
      try checkRange(offset, (count - 1) * stride + 24, in: boxes.length, "\(what) bounding boxes")
      let descriptor = MTLAccelerationStructureBoundingBoxGeometryDescriptor()
      descriptor.boundingBoxBuffer = boxes
      descriptor.boundingBoxBufferOffset = offset
      descriptor.boundingBoxStride = stride
      descriptor.boundingBoxCount = count
      result = descriptor
    case let other?:
      throw MetalKitError.invalidArgument("Unknown geometry type '\(other)'.")
    }
    result.opaque = record.opaque ?? true
    result.intersectionFunctionTableOffset = record.intersectionFunctionTableOffset ?? 0
    return result
  }

  /// An index past the last vertex would make the GPU read outside the buffer.
  private static func checkIndices(
    _ buffer: MTLBuffer, offset: Int, count: Int, type: MTLIndexType, vertexCount: Int, _ what: String
  ) throws {
    guard buffer.storageMode != .private else { return }
    let base = buffer.contents().advanced(by: offset)
    let highest: UInt32
    if type == .uint16 {
      highest = UInt32(UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt16.self), count: count).max() ?? 0)
    } else {
      highest = UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt32.self), count: count).max() ?? 0
    }
    guard highest < vertexCount else {
      throw MetalKitError.invalidArgument("\(what): index \(highest) is out of range for \(vertexCount) vertices.")
    }
  }

  private static func attributeFormat(_ name: String?) throws -> (MTLAttributeFormat, Int) {
    switch name {
    case nil, "Float3": return (.float3, 12)
    case "Float2": return (.float2, 8)
    case "Float4": return (.float4, 16)
    case "Half3": return (.half3, 6)
    case "Half4": return (.half4, 8)
    case let other?: throw MetalKitError.unsupported("Vertex format '\(other)' cannot be used for ray tracing.")
    }
  }

  private static func instanced(
    _ records: [InstanceRecord], usage: MTLAccelerationStructureUsage, device: MTLDevice
  ) throws -> (MTLAccelerationStructureDescriptor, [MTLAccelerationStructure]) {
    let store = MetalStore.shared
    typealias Instance = MTLAccelerationStructureUserIDInstanceDescriptor
    let stride = MemoryLayout<Instance>.stride
    guard let buffer = device.makeBuffer(length: stride * records.count, options: .storageModeShared) else {
      throw MetalKitError.gpu("Failed to allocate the instance buffer.")
    }
    var children: [MTLAccelerationStructure] = []
    var slots: [String: UInt32] = [:]
    let instances = buffer.contents().bindMemory(to: Instance.self, capacity: records.count)
    for (index, record) in records.enumerated() {
      let slot: UInt32
      if let known = slots[record.accelerationStructureId] {
        slot = known
      } else {
        let entry = try store.accelerationStructures.get(record.accelerationStructureId)
        guard !entry.isInstanced else {
          throw MetalKitError.unsupported("instances[\(index)]: an instance must refer to a structure built from geometries.")
        }
        slot = UInt32(children.count)
        slots[record.accelerationStructureId] = slot
        children.append(entry.structure)
      }
      let m = record.transform ?? [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0]
      guard m.count == 12 else {
        throw MetalKitError.invalidArgument("instances[\(index)].transform needs 12 numbers (column-major 4x3).")
      }
      var instance = Instance()
      // Field by field: with C++ interop the matrix has no `init(columns:)`.
      instance.transformationMatrix.columns.0 = MTLPackedFloat3Make(m[0], m[1], m[2])
      instance.transformationMatrix.columns.1 = MTLPackedFloat3Make(m[3], m[4], m[5])
      instance.transformationMatrix.columns.2 = MTLPackedFloat3Make(m[6], m[7], m[8])
      instance.transformationMatrix.columns.3 = MTLPackedFloat3Make(m[9], m[10], m[11])
      var options: MTLAccelerationStructureInstanceOptions = []
      if record.opaque ?? true { options.insert(.opaque) }
      if record.disableTriangleCulling == true { options.insert(.disableTriangleCulling) }
      if record.frontFacingWinding == "CounterClockwise" {
        options.insert(.triangleFrontFacingWindingCounterClockwise)
      }
      instance.options = options
      instance.mask = record.mask ?? 0xff
      instance.intersectionFunctionTableOffset = record.intersectionFunctionTableOffset ?? 0
      instance.accelerationStructureIndex = slot
      instance.userID = record.userId ?? UInt32(index)
      instances[index] = instance
    }
    let descriptor = MTLInstanceAccelerationStructureDescriptor()
    descriptor.instancedAccelerationStructures = children
    descriptor.instanceCount = records.count
    descriptor.instanceDescriptorBuffer = buffer
    descriptor.instanceDescriptorType = .userID
    descriptor.instanceDescriptorStride = stride
    descriptor.usage = usage
    return (descriptor, children)
  }

  private static func encode(_ body: (MTLAccelerationStructureCommandEncoder) -> Void) throws -> MTLCommandBuffer {
    let (_, commandBuffer) = try ExtendedAPI.makeCommandBuffer()
    guard let encoder = commandBuffer.makeAccelerationStructureCommandEncoder() else {
      throw MetalKitError.gpu("Failed to create an acceleration structure encoder.")
    }
    body(encoder)
    encoder.endEncoding()
    return commandBuffer
  }

  private static func scratch(_ device: MTLDevice, _ size: Int) throws -> MTLBuffer {
    guard let buffer = device.makeBuffer(length: max(size, 16), options: .storageModePrivate) else {
      throw MetalKitError.gpu("Failed to allocate \(size) bytes of scratch memory.")
    }
    return buffer
  }

  static func create(_ record: AccelerationStructureRecord, owner: ObjectIdentifier, reply: @escaping InvokeReply) throws {
    let device = try requireSupport()
    let (descriptor, children) = try descriptor(record, device: device)
    let sizes = device.accelerationStructureSizes(descriptor: descriptor)
    guard let structure = device.makeAccelerationStructure(size: sizes.accelerationStructureSize) else {
      throw MetalKitError.gpu("Failed to allocate a \(sizes.accelerationStructureSize)-byte acceleration structure.")
    }
    let scratchBuffer = try scratch(device, sizes.buildScratchBufferSize)
    let refittable = record.refittable ?? false
    let compact = !refittable && record.compact ?? true
    let sizeBuffer = device.makeBuffer(length: 8, options: .storageModeShared)
    let commandBuffer = try encode { encoder in
      if !children.isEmpty { encoder.useResources(children, usage: .read) }
      encoder.build(
        accelerationStructure: structure, descriptor: descriptor, scratchBuffer: scratchBuffer, scratchBufferOffset: 0)
      if compact, let sizeBuffer {
        encoder.writeCompactedSize(accelerationStructure: structure, buffer: sizeBuffer, offset: 0)
      }
    }
    func finish(_ final: MTLAccelerationStructure) -> AccelerationStructureResult {
      let entry = AccelerationStructureEntry(
        structure: final, children: children, refittable: refittable, isInstanced: record.instances != nil)
      return AccelerationStructureResult(
        id: MetalStore.shared.accelerationStructures.insert(entry, owner: owner),
        type: entry.isInstanced ? "Instances" : "Geometries", size: final.size, builtSize: structure.size)
    }
    commandBuffer.addCompletedHandler { buffer in
      if buffer.status == .error {
        reply(.failure(MetalKitError.gpu("Building failed: \(buffer.error?.localizedDescription ?? "unknown error")")))
        return
      }
      let compactedSize = Int(sizeBuffer?.contents().load(as: UInt32.self) ?? 0)
      guard compact, compactedSize > 0, compactedSize < structure.size,
        let small = device.makeAccelerationStructure(size: compactedSize),
        let copy = try? encode({ $0.copyAndCompact(sourceAccelerationStructure: structure, destinationAccelerationStructure: small) })
      else {
        reply(.success(finish(structure)))
        return
      }
      ExtendedAPI.commit(copy, what: "Compaction", reply: reply) { _, _ in finish(small) }
    }
    commandBuffer.commit()
  }

  static func refit(
    _ id: String, _ record: AccelerationStructureRecord, owner: ObjectIdentifier, reply: @escaping InvokeReply
  ) throws {
    let device = try requireSupport()
    let store = MetalStore.shared
    let entry = try store.accelerationStructures.get(id)
    guard entry.refittable else {
      throw MetalKitError.invalidArgument("The acceleration structure was not created with refittable: true.")
    }
    guard entry.isInstanced == (record.instances != nil) else {
      throw MetalKitError.invalidArgument("Refit with the same kind of descriptor the structure was built from.")
    }
    var record = record
    record.refittable = true
    let (descriptor, children) = try descriptor(record, device: device)
    let sizes = device.accelerationStructureSizes(descriptor: descriptor)
    guard sizes.accelerationStructureSize <= entry.structure.size else {
      throw MetalKitError.invalidArgument("Refitting cannot add geometry; create a new acceleration structure.")
    }
    let scratchBuffer = try scratch(device, sizes.refitScratchBufferSize)
    let commandBuffer = try encode { encoder in
      if !children.isEmpty { encoder.useResources(children, usage: .read) }
      encoder.refit(
        sourceAccelerationStructure: entry.structure, descriptor: descriptor, destinationAccelerationStructure: nil,
        scratchBuffer: scratchBuffer, scratchBufferOffset: 0)
    }
    ExtendedAPI.commit(commandBuffer, what: "Refit", reply: reply) { _, _ in
      if entry.isInstanced, store.accelerationStructures.find(id) != nil {
        store.accelerationStructures.set(
          AccelerationStructureEntry(structure: entry.structure, children: children, refittable: true, isInstanced: true),
          id: id, owner: owner)
      }
      return NoResult()
    }
  }
}

extension ExtendedAPI {
  static let rayTracingHandlers: [String: Handler] = [
    "createAccelerationStructure": .async { args, reply in
      try RayTracing.create(try args.next(), owner: args.owner, reply: reply)
    },
    "refitAccelerationStructure": .async { args, reply in
      try RayTracing.refit(try args.next(), try args.next(), owner: args.owner, reply: reply)
    },
    "releaseAccelerationStructure": release(\.accelerationStructures),
  ]
}
