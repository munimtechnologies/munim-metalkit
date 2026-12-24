import Foundation
import Metal
import ModelIO
import simd

// MARK: - Records

struct ResourceReference: Decodable { var id: String }

struct MeshRecord: Decodable {
  var vertexBuffers: [ResourceReference]?
  var vertexCount: Int?
  var primitiveType: String?
  var indexBuffer: ResourceReference?
  var indexCount: Int?
  var indexType: String?
}

struct MeshResult: Encodable {
  struct Submesh: Encodable {
    let indexBuffer: BufferResult?
    let indexCount: Int
    let indexType: String
    let primitiveType: String
    let geometryType: String
    let materialIndex: Int
  }
  struct Bounds: Encodable {
    let min: [Float]
    let max: [Float]
  }
  let id: String
  let vertexBuffers: [BufferResult]
  let vertexCount: Int
  let primitiveType: String
  let indexBuffer: BufferResult?
  let indexCount: Int?
  let indexType: String?
  let submeshes: [Submesh]
  let boundingBox: Bounds?
}

// MARK: - Mesh

/// Geometry plus how to draw it. Loaded meshes are interleaved `position (float3), normal (float3),
/// uv (float2)`: 32 bytes per vertex, `MESH_VERTEX_MSL` in the TypeScript package.
struct MeshEntry {
  static let vertexStride = 32

  struct Submesh {
    var indexOffset: Int
    var indexCount: Int
    var materialIndex: Int
  }

  var vertexBuffers: [(id: String, buffer: MTLBuffer)]
  var vertexCount: Int
  var primitiveName: String
  var primitive: MTLPrimitiveType
  var indexBuffer: (id: String, buffer: MTLBuffer)?
  var indexType: MTLIndexType = .uint32
  var submeshes: [Submesh]
  /// Buffers `releaseMesh` frees (those the module created while loading a file).
  var ownedBufferIds: [String] = []
  var bounds: (SIMD3<Float>, SIMD3<Float>)?

  init(_ record: MeshRecord) throws {
    let store = MetalStore.shared
    let references = record.vertexBuffers ?? []
    guard !references.isEmpty, references.count <= maxViewBuffers else {
      throw MetalKitError.invalidArgument("A mesh needs between 1 and \(maxViewBuffers) vertex buffers.")
    }
    vertexBuffers = try references.map { ($0.id, try store.buffers.get($0.id)) }
    vertexCount = record.vertexCount ?? 0
    guard vertexCount > 0 else { throw MetalKitError.invalidArgument("vertexCount must be greater than 0.") }
    primitiveName = record.primitiveType ?? "Triangle"
    primitive = try MetalParsing.primitiveType(record.primitiveType)
    if let reference = record.indexBuffer {
      let indices = try store.buffers.get(reference.id)
      let (type, size) = try MetalParsing.indexType(record.indexType)
      let count = record.indexCount ?? indices.length / size
      guard count > 0 else { throw MetalKitError.invalidArgument("indexCount must be greater than 0.") }
      try checkRange(0, count * size, in: indices.length, "indexCount")
      indexBuffer = (reference.id, indices)
      indexType = type
      submeshes = [Submesh(indexOffset: 0, indexCount: count, materialIndex: 0)]
    } else {
      submeshes = [Submesh(indexOffset: 0, indexCount: vertexCount, materialIndex: 0)]
    }
  }

  fileprivate init(
    vertices: (String, MTLBuffer), vertexCount: Int, indices: (String, MTLBuffer), submeshes: [Submesh],
    bounds: (SIMD3<Float>, SIMD3<Float>)
  ) {
    vertexBuffers = [vertices]
    self.vertexCount = vertexCount
    primitiveName = "Triangle"
    primitive = .triangle
    indexBuffer = indices
    self.submeshes = submeshes
    ownedBufferIds = [vertices.0, indices.0]
    self.bounds = bounds
  }

  /// Whether the scene renderer can read the first vertex buffer.
  var hasStandardLayout: Bool {
    return vertexBuffers[0].buffer.length >= vertexCount * MeshEntry.vertexStride
  }

  func bindVertices(_ encoder: MTLRenderCommandEncoder) {
    for (index, item) in vertexBuffers.enumerated() {
      encoder.setVertexBuffer(item.buffer, offset: 0, index: index)
    }
  }

  func draw(_ encoder: MTLRenderCommandEncoder, submesh: Submesh, instanceCount: Int = 1, baseInstance: Int = 0) {
    if let indexBuffer {
      encoder.drawIndexedPrimitives(
        type: primitive, indexCount: submesh.indexCount, indexType: indexType, indexBuffer: indexBuffer.buffer,
        indexBufferOffset: submesh.indexOffset, instanceCount: instanceCount, baseVertex: 0, baseInstance: baseInstance)
    } else {
      encoder.drawPrimitives(
        type: primitive, vertexStart: 0, vertexCount: submesh.indexCount, instanceCount: instanceCount,
        baseInstance: baseInstance)
    }
  }

  /// Binds the vertex buffers at `[[buffer(0)]]`... and draws every submesh.
  func draw(_ encoder: MTLRenderCommandEncoder, instanceCount: Int, baseInstance: Int) {
    bindVertices(encoder)
    for submesh in submeshes { draw(encoder, submesh: submesh, instanceCount: instanceCount, baseInstance: baseInstance) }
  }

  var triangleCount: Int {
    let count = submeshes.reduce(0) { $0 + $1.indexCount }
    switch primitive {
    case .triangle: return count / 3
    case .triangleStrip: return max(0, count - 2)
    default: return 0
    }
  }

  func result(id: String) -> MeshResult {
    let typeName = indexType == .uint16 ? "UInt16" : "UInt32"
    let geometry: [MTLPrimitiveType: String] = [
      .point: "TypePoint", .line: "TypeLine", .lineStrip: "TypeLine", .triangle: "TypeTriangle",
      .triangleStrip: "TypeTriangleStrip",
    ]
    let indices = indexBuffer.map { BufferResult($0.buffer, id: $0.id) }
    return MeshResult(
      id: id,
      vertexBuffers: vertexBuffers.map { BufferResult($0.buffer, id: $0.id) },
      vertexCount: vertexCount,
      primitiveType: primitiveName,
      indexBuffer: indices,
      indexCount: indices == nil ? nil : submeshes.reduce(0) { $0 + $1.indexCount },
      indexType: indices == nil ? nil : typeName,
      submeshes: submeshes.map {
        .init(
          indexBuffer: indices, indexCount: $0.indexCount, indexType: typeName, primitiveType: primitiveName,
          geometryType: geometry[primitive] ?? "TypeTriangle", materialIndex: $0.materialIndex)
      },
      boundingBox: bounds.map { .init(min: [$0.x, $0.y, $0.z], max: [$1.x, $1.y, $1.z]) })
  }
}

// MARK: - Loading (Model I/O)

enum MeshLoader {
  static func load(_ data: Data, format: String, owner: ObjectIdentifier) throws -> MeshEntry {
    guard !data.isEmpty else { throw MetalKitError.invalidArgument("The mesh data is empty.") }
    let name = format.lowercased()
    guard name.allSatisfy({ $0.isLetter || $0.isNumber }), MDLAsset.canImportFileExtension(name) else {
      throw MetalKitError.unsupported("Model I/O cannot import '\(format)' files.")
    }
    // MDLAsset only reads files, and picks the importer by extension.
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("munim-metalkit-\(UUID().uuidString).\(name)")
    try data.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    return try load(url, owner: owner)
  }

  static func load(_ url: URL, owner: ObjectIdentifier) throws -> MeshEntry {
    let device = try MetalContext.shared.requireDevice()
    let layout = MDLVertexDescriptor()
    layout.attributes[0] = MDLVertexAttribute(
      name: MDLVertexAttributePosition, format: .float3, offset: 0, bufferIndex: 0)
    layout.attributes[1] = MDLVertexAttribute(name: MDLVertexAttributeNormal, format: .float3, offset: 12, bufferIndex: 0)
    layout.attributes[2] = MDLVertexAttribute(
      name: MDLVertexAttributeTextureCoordinate, format: .float2, offset: 24, bufferIndex: 0)
    layout.layouts[0] = MDLVertexBufferLayout(stride: MeshEntry.vertexStride)

    var error: NSError?
    let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: nil, preserveTopology: false, error: &error)
    if let error { throw MetalKitError.invalidArgument("Could not read the mesh: \(error.localizedDescription)") }
    guard let meshes = asset.childObjects(of: MDLMesh.self) as? [MDLMesh], !meshes.isEmpty else {
      throw MetalKitError.invalidArgument("The file contains no meshes.")
    }

    // Every mesh in the file becomes one mesh: vertices are transformed and concatenated, and each
    // submesh keeps its own index range.
    var vertices = Data()
    var indices: [UInt32] = []
    var submeshes: [MeshEntry.Submesh] = []
    var materials: [String: Int] = [:]
    var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
    var high = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
    for mesh in meshes where mesh.vertexCount > 0 {
      if mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeNormal) == nil {
        mesh.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.5)
      }
      mesh.vertexDescriptor = layout
      guard let buffer = mesh.vertexBuffers.first else { continue }
      let base = UInt32(vertices.count / MeshEntry.vertexStride)
      let transform = MDLTransform.globalTransform(with: mesh, atTime: 0)
      let normalMatrix = simd_float3x3(
        SIMD3(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z),
        SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z),
        SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
      ).inverse.transpose
      var block = Data(bytes: buffer.map().bytes, count: mesh.vertexCount * MeshEntry.vertexStride)
      block.withUnsafeMutableBytes { raw in
        let values = raw.bindMemory(to: Float.self)
        for vertex in 0..<mesh.vertexCount {
          let at = vertex * 8
          let position = transform * SIMD4(values[at], values[at + 1], values[at + 2], 1)
          var normal = normalMatrix * SIMD3(values[at + 3], values[at + 4], values[at + 5])
          let length = simd_length(normal)
          normal = length > 0 ? normal / length : SIMD3(0, 0, 1)
          (values[at], values[at + 1], values[at + 2]) = (position.x, position.y, position.z)
          (values[at + 3], values[at + 4], values[at + 5]) = (normal.x, normal.y, normal.z)
          low = simd_min(low, SIMD3(position.x, position.y, position.z))
          high = simd_max(high, SIMD3(position.x, position.y, position.z))
        }
      }
      vertices.append(block)
      for case let item as MDLSubmesh in mesh.submeshes ?? [] {
        let submesh =
          item.geometryType == .triangles
          ? item : MDLSubmesh(mdlSubmesh: item, indexType: .uInt32, geometryType: .triangles)
        guard let submesh, submesh.geometryType == .triangles, submesh.indexCount > 0 else { continue }
        let map = submesh.indexBuffer(asIndexType: .uInt32).map()
        let source = UnsafeBufferPointer(
          start: map.bytes.assumingMemoryBound(to: UInt32.self), count: submesh.indexCount)
        let material = item.material?.name ?? ""
        let index = materials[material] ?? materials.count
        materials[material] = index
        submeshes.append(.init(indexOffset: indices.count * 4, indexCount: submesh.indexCount, materialIndex: index))
        indices.append(contentsOf: source.lazy.map { $0 + base })
      }
    }
    guard !indices.isEmpty else { throw MetalKitError.invalidArgument("The file contains no triangles.") }
    let vertexCount = vertices.count / MeshEntry.vertexStride
    guard let vertexBuffer = vertices.withUnsafeBytes({
      device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
    }), let indexBuffer = device.makeBuffer(bytes: indices, length: indices.count * 4, options: .storageModeShared)
    else {
      throw MetalKitError.gpu("Failed to allocate the mesh buffers.")
    }
    let buffers = MetalStore.shared.buffers
    return MeshEntry(
      vertices: (buffers.insert(vertexBuffer, owner: owner), vertexBuffer), vertexCount: vertexCount,
      indices: (buffers.insert(indexBuffer, owner: owner), indexBuffer), submeshes: submeshes, bounds: (low, high))
  }
}

extension ExtendedAPI {
  private static func add(_ mesh: MeshEntry, _ args: InvokeArgs) -> MeshResult {
    return mesh.result(id: MetalStore.shared.meshes.insert(mesh, owner: args.owner))
  }

  static let meshHandlers: [String: Handler] = [
    "createMesh": .work { args in add(try MeshEntry(try args.next(MeshRecord.self)), args) },
    "loadMeshFromData": .work { args in
      let data = try args.next(BinaryArg.self).data
      return add(try MeshLoader.load(data, format: try args.next(String.self), owner: args.owner), args)
    },
    "loadMeshFromURL": .async { args, reply in
      let address = try args.next(String.self)
      if let url = URL(string: address), url.isFileURL {
        // Files are read in place, so an .obj finds its .mtl.
        guard FileManager.default.fileExists(atPath: url.path) else {
          throw MetalKitError.invalidArgument("No file at '\(address)'.")
        }
        guard MDLAsset.canImportFileExtension(url.pathExtension) else {
          throw MetalKitError.unsupported("Model I/O cannot import '\(url.pathExtension)' files.")
        }
        reply(.success(add(try MeshLoader.load(url, owner: args.owner), args)))
        return
      }
      let format = URL(string: address)?.pathExtension ?? ""
      fetch(address) { result in
        reply(Result { add(try MeshLoader.load(try result.get(), format: format, owner: args.owner), args) })
      }
    },
    "updateMesh": .work { args in
      let id = try args.next(String.self)
      let old = try MetalStore.shared.meshes.get(id)
      var record = try args.next(MeshRecord.self)
      record.vertexBuffers = record.vertexBuffers ?? old.vertexBuffers.map { ResourceReference(id: $0.id) }
      record.vertexCount = record.vertexCount ?? old.vertexCount
      record.primitiveType = record.primitiveType ?? old.primitiveName
      if record.indexBuffer == nil, let indices = old.indexBuffer {
        record.indexBuffer = ResourceReference(id: indices.id)
        record.indexType = record.indexType ?? (old.indexType == .uint16 ? "UInt16" : "UInt32")
      }
      var mesh = try MeshEntry(record)
      if record.indexCount == nil, record.indexBuffer?.id == old.indexBuffer?.id, old.indexBuffer != nil {
        mesh.submeshes = old.submeshes
      }
      mesh.ownedBufferIds = old.ownedBufferIds
      MetalStore.shared.meshes.set(mesh, id: id, owner: args.owner)
      return NoResult()
    },
    "releaseMesh": .work { args in
      let id = try args.next(String.self)
      for buffer in MetalStore.shared.meshes.find(id)?.ownedBufferIds ?? [] { MetalStore.shared.releaseBuffer(buffer) }
      MetalStore.shared.meshes.remove(id)
      return NoResult()
    },
  ]
}
