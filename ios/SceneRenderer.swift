import Foundation
import Metal
import simd

// MARK: - Records

struct Vector3Record: Decodable {
  var x: Float?
  var y: Float?
  var z: Float?
  var simd: SIMD3<Float> { SIMD3(x ?? 0, y ?? 0, z ?? 0) }
}

struct MaterialRecord: Decodable {
  var diffuseColor: ColorRecord?
  var specularColor: ColorRecord?
  var shininess: Float?
  var diffuseTexture: ResourceReference?
  var normalTexture: ResourceReference?
  var specularTexture: ResourceReference?
  var emissiveTexture: ResourceReference?
  var metallicTexture: ResourceReference?
  var roughnessTexture: ResourceReference?
  var occlusionTexture: ResourceReference?
}

struct SceneMeshRecord: Decodable {
  var id: String
  /// 16 numbers, column-major.
  var transform: [Float]?
  /// Overrides the submeshes' material indices.
  var materialIndex: Int?
}

struct SceneRecord: Decodable {
  var meshes: [SceneMeshRecord]?
  var materials: [MaterialRecord]?
  var animations: [ResourceReference]?
  var ambientLightColor: ColorRecord?
  var directionalLightColor: ColorRecord?
  var directionalLightDirection: Vector3Record?
}

struct CameraRecord: Decodable {
  var position: Vector3Record
  var target: Vector3Record?
  var up: Vector3Record?
  /// Vertical field of view in degrees.
  var fov: Float?
  var near: Float?
  var far: Float?
  var aspectRatio: Float?
}

struct AttenuationRecord: Decodable {
  var constant: Float?
  var linear: Float?
  var quadratic: Float?
  var simd: SIMD4<Float> { SIMD4(constant ?? 1, linear ?? 0, quadratic ?? 0, 0) }
}

struct PointLightRecord: Decodable {
  var position: Vector3Record
  var color: ColorRecord?
  var intensity: Float?
  var attenuation: AttenuationRecord?
}

struct SpotLightRecord: Decodable {
  var position: Vector3Record
  var direction: Vector3Record
  var color: ColorRecord?
  var intensity: Float?
  /// Degrees from the axis.
  var innerConeAngle: Float?
  var outerConeAngle: Float?
  var attenuation: AttenuationRecord?
}

struct LightingRecord: Decodable {
  var ambientColor: ColorRecord?
  var directionalColor: ColorRecord?
  var directionalDirection: Vector3Record?
  var pointLights: [PointLightRecord]?
  var spotLights: [SpotLightRecord]?
}

struct SceneRenderRecord: Decodable {
  var textureId: String
  var scene: SceneRecord
  var camera: CameraRecord?
  var lighting: LightingRecord?
  var clearColor: ColorRecord?
}

// MARK: - Scene

/// A resolved scene: strong references to everything it draws.
struct MetalScene {
  struct Material {
    var uniforms = MaterialUniforms()
    var textures = [MTLTexture?](repeating: nil, count: 7)
  }

  let meshes: [(mesh: MeshEntry, transform: simd_float4x4, material: Int?)]
  let materials: [Material]
  let defaultLighting: LightingRecord

  init(_ record: SceneRecord) throws {
    let store = MetalStore.shared
    meshes = try (record.meshes ?? []).enumerated().map { index, item in
      let mesh = try store.meshes.get(item.id)
      guard mesh.hasStandardLayout else {
        throw MetalKitError.invalidArgument(
          "meshes[\(index)]: scenes draw meshes whose first vertex buffer is float3 position, float3 normal, float2 uv.")
      }
      let m = item.transform ?? []
      guard m.isEmpty || m.count == 16 else {
        throw MetalKitError.invalidArgument("meshes[\(index)].transform needs 16 numbers (column-major).")
      }
      let transform =
        m.isEmpty
        ? matrix_identity_float4x4
        : simd_float4x4(
          SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]), SIMD4(m[8], m[9], m[10], m[11]),
          SIMD4(m[12], m[13], m[14], m[15]))
      return (mesh, transform, item.materialIndex)
    }
    materials = try (record.materials ?? []).map { item in
      var material = Material()
      material.uniforms.diffuse = item.diffuseColor?.simd ?? SIMD4(0.8, 0.8, 0.8, 1)
      let specular = item.specularColor?.simd ?? SIMD4(0.5, 0.5, 0.5, 1)
      material.uniforms.specular = SIMD4(specular.x, specular.y, specular.z, max(1, item.shininess ?? 32))
      let references = [
        item.diffuseTexture, item.normalTexture, item.specularTexture, item.emissiveTexture, item.metallicTexture,
        item.roughnessTexture, item.occlusionTexture,
      ]
      for (slot, reference) in references.enumerated() {
        guard let reference else { continue }
        let texture = try store.textures.get(reference.id)
        guard texture.textureType == .type2D, texture.usage.contains(.shaderRead) else {
          throw MetalKitError.invalidArgument("Material textures must be 2D textures with the 'ShaderRead' usage.")
        }
        material.textures[slot] = texture
        material.uniforms.textureMask |= 1 << UInt32(slot)
      }
      return material
    }
    for reference in record.animations ?? [] {
      let animation = try store.animations.get(reference.id)
      if !animation.isRunning { animation.start() }
    }
    defaultLighting = LightingRecord(
      ambientColor: record.ambientLightColor, directionalColor: record.directionalLightColor,
      directionalDirection: record.directionalLightDirection)
  }

  var triangleCount: Int { meshes.reduce(0) { $0 + $1.mesh.triangleCount } }
}

/// Memory layouts shared with `SceneRenderer.source`: only float4 / uint4 members, so Swift and MSL
/// agree on every offset.
struct MaterialUniforms {
  var diffuse = SIMD4<Float>(0.8, 0.8, 0.8, 1)
  /// rgb, shininess
  var specular = SIMD4<Float>(0.5, 0.5, 0.5, 32)
  var textureMask: UInt32 = 0
  var padding = SIMD3<UInt32>(repeating: 0)
}

private struct ObjectUniforms {
  var modelViewProjection = matrix_identity_float4x4
  var model = matrix_identity_float4x4
  var normal = matrix_identity_float4x4
}

private struct LightUniform {
  var position = SIMD4<Float>(repeating: 0)
  var direction = SIMD4<Float>(repeating: 0)
  var color = SIMD4<Float>(repeating: 0)
  var attenuation = SIMD4<Float>(1, 0, 0, 0)
  /// cos(inner), cos(outer), 1 for spots
  var cone = SIMD4<Float>(repeating: 0)
}

private struct SceneUniforms {
  var cameraPosition = SIMD4<Float>(repeating: 0)
  var ambient = SIMD4<Float>(repeating: 0)
  var directionalColor = SIMD4<Float>(repeating: 0)
  var directionalDirection = SIMD4<Float>(0, -1, 0, 0)
  var lightCount = SIMD4<UInt32>(repeating: 0)
}

// MARK: - Renderer

/// Forward renderer behind `setScene` and the view's `scene`, `camera` and `lighting` props:
/// Blinn-Phong shading with one directional light, point and spot lights, and material textures.
final class SceneRenderer: @unchecked Sendable {
  static let shared = SceneRenderer()
  static let maxLights = 16

  private let lock = NSLock()
  private var pipelines: [String: MTLRenderPipelineState] = [:]
  private var library: MTLLibrary?
  private var depthState: MTLDepthStencilState?

  private func pipeline(color: MTLPixelFormat, depthStencil: MTLPixelFormat, sampleCount: Int) throws -> MTLRenderPipelineState {
    let device = try MetalContext.shared.requireDevice()
    let key = "\(color.rawValue)-\(depthStencil.rawValue)-\(sampleCount)"
    return try lock.withLock {
      if let known = pipelines[key] { return known }
      do {
        let library = try library ?? device.makeLibrary(source: SceneRenderer.source, options: nil)
        self.library = library
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "munim-metalkit scene"
        descriptor.vertexFunction = library.makeFunction(name: "munim_scene_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "munim_scene_fragment")
        descriptor.colorAttachments[0].pixelFormat = color
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        descriptor.depthAttachmentPixelFormat = depthStencil
        if MetalParsing.hasStencil(depthStencil) { descriptor.stencilAttachmentPixelFormat = depthStencil }
        descriptor.rasterSampleCount = sampleCount
        let state = try device.makeRenderPipelineState(descriptor: descriptor)
        pipelines[key] = state
        return state
      } catch {
        throw MetalKitError.gpu("Failed to build the scene pipeline: \(error.localizedDescription)")
      }
    }
  }

  private func depthTest(_ device: MTLDevice) -> MTLDepthStencilState? {
    return lock.withLock {
      if depthState == nil {
        let descriptor = MTLDepthStencilDescriptor()
        descriptor.depthCompareFunction = .less
        descriptor.isDepthWriteEnabled = true
        depthState = device.makeDepthStencilState(descriptor: descriptor)
      }
      return depthState
    }
  }

  private static func viewProjection(_ camera: CameraRecord, aspect: Float) throws -> simd_float4x4 {
    let eye = camera.position.simd
    let forward = (camera.target?.simd ?? .zero) - eye
    let up = camera.up?.simd ?? SIMD3(0, 1, 0)
    let (near, far, fov) = (camera.near ?? 0.1, camera.far ?? 1000, camera.fov ?? 60)
    guard simd_length(forward) > 0, simd_length(simd_cross(forward, up)) > 0 else {
      throw MetalKitError.invalidArgument("The camera's position, target and up must span a view direction.")
    }
    guard near > 0, far > near, fov > 0, fov < 180 else {
      throw MetalKitError.invalidArgument("The camera needs 0 < near < far and a fov between 0 and 180 degrees.")
    }
    let z = -simd_normalize(forward)
    let x = simd_normalize(simd_cross(up, z))
    let y = simd_cross(z, x)
    let view = simd_float4x4(
      SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0),
      SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1))
    let scale = 1 / tan(fov * .pi / 360)
    let depth = far / (near - far)
    let projection = simd_float4x4(
      SIMD4(scale / aspect, 0, 0, 0), SIMD4(0, scale, 0, 0), SIMD4(0, 0, depth, -1), SIMD4(0, 0, depth * near, 0))
    return projection * view
  }

  /// Checks a camera without drawing, so a bad one is reported once instead of every frame.
  static func validate(_ camera: CameraRecord) throws {
    _ = try viewProjection(camera, aspect: 1)
  }

  static func validate(_ lighting: LightingRecord) throws {
    guard (lighting.pointLights?.count ?? 0) + (lighting.spotLights?.count ?? 0) <= maxLights else {
      throw MetalKitError.invalidArgument("A scene can have at most \(maxLights) point and spot lights.")
    }
  }

  func draw(
    _ scene: MetalScene, camera: CameraRecord?, lighting: LightingRecord?, encoder: MTLRenderCommandEncoder,
    size: (Int, Int), color: MTLPixelFormat, depthStencil: MTLPixelFormat, sampleCount: Int
  ) throws {
    let camera = camera ?? CameraRecord(position: Vector3Record(x: 0, y: 0, z: 5))
    let lighting = lighting ?? scene.defaultLighting
    let state = try pipeline(color: color, depthStencil: depthStencil, sampleCount: sampleCount)
    var aspect = Float(size.0) / Float(max(1, size.1))
    if let fixed = camera.aspectRatio, fixed > 0 { aspect = fixed }
    let viewProjection = try SceneRenderer.viewProjection(camera, aspect: aspect)

    var uniforms = SceneUniforms()
    uniforms.cameraPosition = SIMD4(camera.position.simd, 1)
    uniforms.ambient = lighting.ambientColor?.simd ?? SIMD4(0.15, 0.15, 0.15, 1)
    uniforms.directionalColor = lighting.directionalColor?.simd ?? SIMD4(1, 1, 1, 1)
    let direction = lighting.directionalDirection?.simd ?? SIMD3(-0.4, -0.8, -0.6)
    uniforms.directionalDirection =
      simd_length(direction) > 0 ? SIMD4(simd_normalize(direction), 0) : SIMD4(0, -1, 0, 0)
    var lights = (lighting.pointLights ?? []).map { light in
      LightUniform(
        position: SIMD4(light.position.simd, 1), color: (light.color?.simd ?? SIMD4(repeating: 1)) * (light.intensity ?? 1),
        attenuation: light.attenuation?.simd ?? SIMD4(1, 0, 0, 0))
    }
    lights += (lighting.spotLights ?? []).map { light in
      let axis = light.direction.simd
      let inner = light.innerConeAngle ?? 20
      return LightUniform(
        position: SIMD4(light.position.simd, 1),
        direction: simd_length(axis) > 0 ? SIMD4(simd_normalize(axis), 0) : SIMD4(0, -1, 0, 0),
        color: (light.color?.simd ?? SIMD4(repeating: 1)) * (light.intensity ?? 1),
        attenuation: light.attenuation?.simd ?? SIMD4(1, 0, 0, 0),
        cone: SIMD4(cos(inner * .pi / 180), cos(max(inner + 0.1, light.outerConeAngle ?? 30) * .pi / 180), 1, 0))
    }
    lights = Array(lights.prefix(SceneRenderer.maxLights))
    uniforms.lightCount.x = UInt32(lights.count)
    if lights.isEmpty { lights = [LightUniform()] }

    encoder.setRenderPipelineState(state)
    if depthStencil != .invalid, let depth = depthTest(encoder.device) { encoder.setDepthStencilState(depth) }
    encoder.setCullMode(.none)
    encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
    encoder.setFragmentBytes(&lights, length: MemoryLayout<LightUniform>.stride * lights.count, index: 2)
    for item in scene.meshes {
      let m = item.transform
      let upper = simd_float3x3(
        SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z), SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
        SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
      ).inverse.transpose
      var object = ObjectUniforms(
        modelViewProjection: viewProjection * m, model: m,
        normal: simd_float4x4(
          SIMD4(upper.columns.0, 0), SIMD4(upper.columns.1, 0), SIMD4(upper.columns.2, 0), SIMD4(0, 0, 0, 1)))
      encoder.setVertexBuffer(item.mesh.vertexBuffers[0].buffer, offset: 0, index: 0)
      encoder.setVertexBytes(&object, length: MemoryLayout<ObjectUniforms>.stride, index: 1)
      for submesh in item.mesh.submeshes {
        let index = item.material ?? submesh.materialIndex
        let material = scene.materials.indices.contains(index) ? scene.materials[index] : MetalScene.Material()
        var materialUniforms = material.uniforms
        encoder.setFragmentBytes(&materialUniforms, length: MemoryLayout<MaterialUniforms>.stride, index: 0)
        for (slot, texture) in material.textures.enumerated() { encoder.setFragmentTexture(texture, index: slot) }
        item.mesh.draw(encoder, submesh: submesh)
      }
    }
  }

  static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct MeshVertex { packed_float3 position; packed_float3 normal; packed_float2 uv; };
    struct ObjectUniforms { float4x4 modelViewProjection; float4x4 model; float4x4 normal; };
    struct MaterialUniforms { float4 diffuse; float4 specular; uint textureMask; uint3 padding; };
    struct SceneUniforms {
      float4 cameraPosition; float4 ambient; float4 directionalColor; float4 directionalDirection; uint4 lightCount;
    };
    struct Light { float4 position; float4 direction; float4 color; float4 attenuation; float4 cone; };
    struct SceneOut { float4 position [[position]]; float3 world; float3 normal; float2 uv; };

    vertex SceneOut munim_scene_vertex(uint vid [[vertex_id]],
                                       const device MeshVertex *vertices [[buffer(0)]],
                                       constant ObjectUniforms &object [[buffer(1)]]) {
      MeshVertex v = vertices[vid];
      SceneOut out;
      out.position = object.modelViewProjection * float4(float3(v.position), 1.0);
      out.world = (object.model * float4(float3(v.position), 1.0)).xyz;
      out.normal = (object.normal * float4(float3(v.normal), 0.0)).xyz;
      out.uv = float2(v.uv);
      return out;
    }

    static float3 shade(float3 l, float3 n, float3 v, float3 diffuse, float3 specular, float shininess) {
      float lambert = max(dot(n, l), 0.0);
      float3 h = normalize(l + v);
      float highlight = lambert > 0.0 ? pow(max(dot(n, h), 0.0), shininess) : 0.0;
      return diffuse * lambert + specular * highlight;
    }

    fragment float4 munim_scene_fragment(SceneOut in [[stage_in]],
                                         constant MaterialUniforms &material [[buffer(0)]],
                                         constant SceneUniforms &scene [[buffer(1)]],
                                         constant Light *lights [[buffer(2)]],
                                         texture2d<float> diffuseMap [[texture(0)]],
                                         texture2d<float> normalMap [[texture(1)]],
                                         texture2d<float> specularMap [[texture(2)]],
                                         texture2d<float> emissiveMap [[texture(3)]],
                                         texture2d<float> metallicMap [[texture(4)]],
                                         texture2d<float> roughnessMap [[texture(5)]],
                                         texture2d<float> occlusionMap [[texture(6)]]) {
      constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
      uint mask = material.textureMask;
      float4 base = material.diffuse;
      if (mask & 1u) { base *= diffuseMap.sample(s, in.uv); }
      float3 v = normalize(scene.cameraPosition.xyz - in.world);
      float3 n = normalize(in.normal);
      if (dot(n, v) < 0.0) { n = -n; }
      if (mask & 2u) {
        // Tangent frame from screen-space derivatives: the meshes carry no tangents.
        float3 dp1 = dfdx(in.world), dp2 = dfdy(in.world);
        float2 du1 = dfdx(in.uv), du2 = dfdy(in.uv);
        float3 t = cross(dp2, n) * du1.x + cross(n, dp1) * du2.x;
        float3 b = cross(dp2, n) * du1.y + cross(n, dp1) * du2.y;
        float size = max(dot(t, t), dot(b, b));
        if (size > 0.0) {
          float scale = rsqrt(size);
          n = normalize(float3x3(t * scale, b * scale, n) * (normalMap.sample(s, in.uv).xyz * 2.0 - 1.0));
        }
      }
      float3 specular = material.specular.rgb;
      if (mask & 4u) { specular *= specularMap.sample(s, in.uv).rgb; }
      float shininess = material.specular.w;
      if (mask & 32u) {
        float smoothness = 1.0 - roughnessMap.sample(s, in.uv).r;
        shininess = max(1.0, shininess * smoothness * smoothness);
        specular *= smoothness;
      }
      float3 diffuse = base.rgb;
      if (mask & 16u) {
        float metallic = metallicMap.sample(s, in.uv).r;
        specular = mix(specular, base.rgb, metallic);
        diffuse *= 1.0 - metallic;
      }
      float occlusion = (mask & 64u) ? occlusionMap.sample(s, in.uv).r : 1.0;
      float3 color = scene.ambient.rgb * base.rgb * occlusion;
      color += scene.directionalColor.rgb
        * shade(-scene.directionalDirection.xyz, n, v, diffuse, specular, shininess);
      for (uint i = 0; i < scene.lightCount.x; i++) {
        constant Light &light = lights[i];
        float3 offset = light.position.xyz - in.world;
        float distance = length(offset);
        float3 l = offset / max(distance, 1e-5);
        float falloff = 1.0 / max(light.attenuation.x + light.attenuation.y * distance
                                  + light.attenuation.z * distance * distance, 1e-5);
        if (light.cone.z > 0.0) {
          falloff *= smoothstep(light.cone.y, light.cone.x, dot(-l, light.direction.xyz));
        }
        color += light.color.rgb * falloff * shade(l, n, v, diffuse, specular, shininess);
      }
      if (mask & 8u) { color += emissiveMap.sample(s, in.uv).rgb; }
      return float4(color * base.a, base.a);
    }
    """

  /// Renders a scene into a texture (`renderScene`).
  func render(_ record: SceneRenderRecord, reply: @escaping InvokeReply) throws {
    let texture = try MetalStore.shared.textures.get(record.textureId)
    guard texture.usage.contains(.renderTarget), texture.sampleCount == 1, texture.textureType == .type2D,
      !MetalParsing.isDepthOrStencil(texture.pixelFormat)
    else {
      throw MetalKitError.invalidArgument("renderScene needs a 2D color texture with the 'RenderTarget' usage.")
    }
    let scene = try MetalScene(record.scene)
    if let camera = record.camera { try SceneRenderer.validate(camera) }
    if let lighting = record.lighting { try SceneRenderer.validate(lighting) }
    let (device, commandBuffer) = try ExtendedAPI.makeCommandBuffer()
    let depth = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .depth32Float, width: texture.width, height: texture.height, mipmapped: false)
    depth.usage = .renderTarget
    depth.storageMode = .private
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor = record.clearColor?.mtl ?? MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
    pass.depthAttachment.texture = device.makeTexture(descriptor: depth)
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.clearDepth = 1
    pass.depthAttachment.storeAction = .dontCare
    // Build the pipeline before an encoder exists, so a failure leaves nothing open.
    _ = try pipeline(color: texture.pixelFormat, depthStencil: .depth32Float, sampleCount: 1)
    guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
      throw MetalKitError.gpu("Failed to create a render command encoder.")
    }
    do {
      defer { encoder.endEncoding() }
      try draw(
        scene, camera: record.camera, lighting: record.lighting, encoder: encoder, size: (texture.width, texture.height),
        color: texture.pixelFormat, depthStencil: .depth32Float, sampleCount: 1)
    }
    ExtendedAPI.commit(commandBuffer, what: "Scene", reply: reply) { _, _ in NoResult() }
  }
}

extension ExtendedAPI {
  static let sceneHandlers: [String: Handler] = [
    // Applied to every mounted view, like the other view-control methods.
    "setScene": .main { args in
      let scene = try args.optional(SceneRecord.self).map { try MetalScene($0) }
      MetalViewRegistry.views.forEach { $0.scene = scene }
      return NoResult()
    },
    "updateCamera": .main { args in
      let camera = try args.optional(CameraRecord.self)
      if let camera { try SceneRenderer.validate(camera) }
      MetalViewRegistry.views.forEach { $0.camera = camera }
      return NoResult()
    },
    "updateLighting": .main { args in
      let lighting = try args.optional(LightingRecord.self)
      if let lighting { try SceneRenderer.validate(lighting) }
      MetalViewRegistry.views.forEach { $0.lighting = lighting }
      return NoResult()
    },
    "renderScene": .async { args, reply in try SceneRenderer.shared.render(try args.next(), reply: reply) },
  ]
}
