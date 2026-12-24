import MunimMetalkit, {
  MESH_VERTEX_MSL,
  type DrawCall,
  type MTLPixelFormat,
  type MetalCapabilities,
  type RenderPass,
  type TextureUsage,
} from "munim-metalkit";

/**
 * Checks of the descriptor-driven API. Each one computes something on the GPU (or the canvas) whose
 * result is known, and compares the numbers that come back.
 */

type Check = (name: string, body: () => Promise<string>) => Promise<void>;
type ExpectRejection = (
  promise: Promise<unknown>,
  code: string,
) => Promise<string>;

const HEADER = `
#include <metal_stdlib>
using namespace metal;
`;

const RENDER_SHADER = `${HEADER}
struct VIn { float2 position [[attribute(0)]]; float4 color [[attribute(1)]]; };
struct VOut { float4 position [[position]]; float4 color; };

vertex VOut attribute_vertex(VIn in [[stage_in]], uint iid [[instance_id]],
                             constant float4 *offsets [[buffer(29)]]) {
  VOut out;
  out.position = float4(in.position + offsets[iid].xy, offsets[iid].z, 1.0);
  out.color = in.color;
  return out;
}
fragment float4 color_fragment(VOut in [[stage_in]]) { return in.color; }

vertex VOut fullscreen(uint vid [[vertex_id]]) {
  float2 p = float2((vid << 1) & 2, vid & 2);
  VOut out;
  out.position = float4(p * 2.0 - 1.0, 0.5, 1.0);
  out.color = float4(1.0, 0.5, 0.0, 0.5);
  return out;
}
fragment float4 sample_fragment(VOut in [[stage_in]], texture2d<float> image [[texture(0)]],
                                sampler s [[sampler(0)]]) {
  return image.sample(s, float2(1.25, 0.25));
}

struct MeshOut { float4 position [[position]]; };
using QuadMesh = metal::mesh<MeshOut, void, 4, 2, topology::triangle>;
[[mesh]] void quad_mesh(QuadMesh output, uint thread_id [[thread_index_in_threadgroup]]) {
  if (thread_id != 0) { return; }
  output.set_primitive_count(2);
  const float2 corners[4] = { float2(-1, -1), float2(0, -1), float2(-1, 1), float2(0, 1) };
  for (uint i = 0; i < 4; i++) {
    MeshOut v;
    v.position = float4(corners[i], 0.5, 1.0);
    output.set_vertex(i, v);
  }
  const uchar indices[6] = { 0, 1, 2, 2, 1, 3 };
  for (uint i = 0; i < 6; i++) { output.set_index(i, indices[i]); }
}
fragment float4 green_fragment() { return float4(0.0, 1.0, 0.0, 1.0); }
`;

const COMPUTE_SHADER = `${HEADER}
constant float scale [[function_constant(0)]];
constant bool negate [[function_constant(1)]];
constant int2 shift [[function_constant(2)]];
constant bool has_shift = is_function_constant_defined(shift);

kernel void scaled(device float *data [[buffer(0)]], uint id [[thread_position_in_grid]]) {
  float value = data[id] * scale;
  if (negate) { value = -value; }
  if (has_shift) { value += float(shift.x + shift.y); }
  data[id] = value;
}
kernel void add_one(device float *data [[buffer(0)]], uint id [[thread_position_in_grid]]) {
  data[id] += 1.0;
}
kernel void add_macro(device float *data [[buffer(0)]], uint id [[thread_position_in_grid]]) {
#ifdef AMOUNT
  data[id] += AMOUNT;
#endif
}
struct Arguments {
  device float *output;
  constant float *input;
  texture2d<float> image;
  sampler s;
};
kernel void from_arguments(constant Arguments &args [[buffer(0)]], uint id [[thread_position_in_grid]]) {
  args.output[id] = args.input[id] + args.image.sample(args.s, float2(0.5)).r * 100.0;
}
kernel void sum_group(device float *data [[buffer(0)]], threadgroup float *shared [[threadgroup(0)]],
                      uint id [[thread_index_in_threadgroup]], uint group [[threadgroup_position_in_grid]]) {
  shared[id] = data[id];
  threadgroup_barrier(mem_flags::mem_threadgroup);
  if (id == 0) {
    float total = 0.0;
    for (uint i = 0; i < 4; i++) { total += shared[i]; }
    data[4] = total;
  }
}
kernel void sample_texture(texture2d<float> image [[texture(0)]], device float4 *out [[buffer(0)]],
                           uint id [[thread_position_in_grid]]) {
  out[id] = image.read(uint2(id, 0));
}
`;

const TRACE_SHADER = `${HEADER}
#include <metal_raytracing>
using namespace raytracing;

// One ray per thread, straight down -z from (origins[i], 5). Writes distance (or -1) and an id.
kernel void trace(primitive_acceleration_structure scene [[buffer(0)]],
                  constant float4 *origins [[buffer(1)]], device float2 *hits [[buffer(2)]],
                  uint id [[thread_position_in_grid]]) {
  ray r(float3(origins[id].xy, 5.0), float3(0.0, 0.0, -1.0), 0.0, 100.0);
  intersector<triangle_data> i;
  auto hit = i.intersect(r, scene);
  hits[id] = hit.type == intersection_type::none ? float2(-1.0) : float2(hit.distance, float(hit.primitive_id));
}
kernel void trace_instances(instance_acceleration_structure scene [[buffer(0)]],
                            constant float4 *origins [[buffer(1)]], device float2 *hits [[buffer(2)]],
                            uint id [[thread_position_in_grid]]) {
  ray r(float3(origins[id].xy, 5.0), float3(0.0, 0.0, -1.0), 0.0, 100.0);
  intersection_params params;
  intersection_query<instancing, triangle_data> query(r, scene, 0xff, params);
  while (query.next()) {}
  hits[id] = query.get_committed_intersection_type() == intersection_type::none
    ? float2(-1.0)
    : float2(query.get_committed_distance(), float(query.get_committed_user_instance_id()));
}
kernel void trace_boxes(primitive_acceleration_structure scene [[buffer(0)]],
                        constant float4 *origins [[buffer(1)]], device float2 *hits [[buffer(2)]],
                        uint id [[thread_position_in_grid]]) {
  ray r(float3(origins[id].xy, 5.0), float3(0.0, 0.0, -1.0), 0.0, 100.0);
  intersection_params params;
  intersection_query<> query(r, scene, params);
  float2 result = float2(-1.0);
  while (query.next()) {
    if (query.get_candidate_intersection_type() == intersection_type::bounding_box) {
      result = float2(1.0, float(query.get_candidate_primitive_id()));
    }
  }
  hits[id] = result;
}
`;

const TENSOR_SHADER = `
#include <metal_stdlib>
#include <metal_tensor>
using namespace metal;
kernel void double_tensor(tensor<device float, dextents<int, 2>> t [[buffer(0)]],
                          uint2 id [[thread_position_in_grid]]) {
  t[int(id.x), int(id.y)] = t[int(id.x), int(id.y)] * 2.0;
}
`;

const OBJ_QUAD = `
v -1 -1 0
v 1 -1 0
v 1 1 0
v -1 1 0
vt 0 0
vt 1 0
vt 1 1
vt 0 1
f 1/1 2/2 3/3 4/4
`;

const ORANGE = [255, 128, 0, 255];

function near(actual: number, expected: number, tolerance: number) {
  return Math.abs(actual - expected) <= tolerance;
}

function expectNear(
  actual: ArrayLike<number>,
  expected: ArrayLike<number>,
  tolerance: number,
  what: string,
) {
  const values = Array.from(actual);
  const wanted = Array.from(expected);
  if (
    values.length !== wanted.length ||
    values.some((value, i) => !near(value, wanted[i]!, tolerance))
  ) {
    throw new Error(
      `${what}: [${values.slice(0, 16).join(", ")}], expected [${wanted.slice(0, 16).join(", ")}]`,
    );
  }
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function floats(bufferId: string) {
  return new Float32Array(await MunimMetalkit.getBufferContents(bufferId));
}

function target(
  size: number,
  pixelFormat: MTLPixelFormat = "RGBA8Unorm",
  usage: TextureUsage[] = ["RenderTarget", "ShaderRead"],
) {
  return MunimMetalkit.createTexture({
    width: size,
    height: size,
    pixelFormat,
    usage,
  });
}

/** Texel (x, y) of an RGBA8 texture. */
async function pixel(textureId: string, x: number, y: number) {
  return new Uint8Array(
    await MunimMetalkit.readTexture(textureId, { x, y, width: 1, height: 1 }),
  );
}

export async function runGpuChecks(
  check: Check,
  expectRejection: ExpectRejection,
  caps: MetalCapabilities,
) {
  const render = await MunimMetalkit.createShaderLibrary(RENDER_SHADER);
  const compute = await MunimMetalkit.createShaderLibrary(COMPUTE_SHADER);

  const fullscreen = (options: object = {}) =>
    MunimMetalkit.createRenderPipelineState({
      libraryId: render,
      vertexFunction: "fullscreen",
      fragmentFunction: "color_fragment",
      colorAttachments: [{ pixelFormat: "RGBA8Unorm" }],
      ...options,
    });

  // Shader and pipeline options

  await check(
    "shader options: macros, language version, math mode",
    async () => {
      const library = await MunimMetalkit.createShaderLibrary(COMPUTE_SHADER, {
        languageVersion: "3.0",
        mathMode: "Safe",
        optimizationLevel: "Size",
        preprocessorMacros: { AMOUNT: 2.5 },
      });
      const pipeline = await MunimMetalkit.createComputePipelineState(
        library,
        "add_macro",
      );
      const buffer = await MunimMetalkit.createBufferWithData(
        new Float32Array([1, 2]),
      );
      await MunimMetalkit.dispatchComputeBatch([
        {
          pipelineId: pipeline.id,
          buffers: [buffer.id],
          threads: { width: 2 },
        },
      ]);
      expectNear(await floats(buffer.id), [3.5, 4.5], 0, "macro result");
      return expectRejection(
        MunimMetalkit.createShaderLibrary("", {
          languageVersion: "9.9" as "3.0",
        }),
        "ERR_INVALID_ARGUMENT",
      );
    },
  );

  await check("function constants specialize a kernel", async () => {
    const info = await MunimMetalkit.getFunctionConstants(compute, "scaled");
    const types = info.map((c) => `${c.name}:${c.type}`).join(" ");
    if (types !== "scale:float negate:bool shift:int2") throw new Error(types);
    const pipeline = await MunimMetalkit.createComputePipelineState(
      compute,
      "scaled",
      { constants: { scale: 3, negate: true, shift: [10, 20] } },
    );
    const buffer = await MunimMetalkit.createBufferWithData(
      new Float32Array([1, 2]),
    );
    await MunimMetalkit.dispatchCompute(
      pipeline.id,
      [buffer.id],
      { width: 1 },
      {
        threadsPerThreadgroup: { width: 2 },
      },
    );
    expectNear(await floats(buffer.id), [27, 24], 0, "specialized kernel");
    await expectRejection(
      MunimMetalkit.createComputePipelineState(compute, "scaled"),
      "ERR_INVALID_ARGUMENT",
    );
    await expectRejection(
      MunimMetalkit.createComputePipelineState(compute, "scaled", {
        constants: { scale: 1, negate: true, typo: 1 },
      }),
      "ERR_INVALID_ARGUMENT",
    );
    return types;
  });

  await check("binary archive is saved and loaded", async () => {
    const name = "munim-metalkit-selftest.metalarchive";
    const archive = await MunimMetalkit.createBinaryArchive();
    await MunimMetalkit.createComputePipelineState(compute, "add_one", {
      binaryArchiveId: archive.id,
    });
    const uri = await MunimMetalkit.serializeBinaryArchive(archive.id, name);
    const loaded = await MunimMetalkit.createBinaryArchive(name);
    if (!loaded.loadedFromDisk) throw new Error("not loaded from disk");
    await MunimMetalkit.createComputePipelineState(compute, "add_one", {
      binaryArchiveId: loaded.id,
    });
    await expectRejection(
      MunimMetalkit.serializeBinaryArchive(archive.id, "../escape"),
      "ERR_INVALID_ARGUMENT",
    );
    return uri.slice(0, 7);
  });

  // Offscreen rendering

  await check(
    "offscreen render: vertex descriptor, index buffer, instances, depth",
    async () => {
      const pipeline = await MunimMetalkit.createRenderPipelineState({
        libraryId: render,
        vertexFunction: "attribute_vertex",
        fragmentFunction: "color_fragment",
        colorAttachments: [{ pixelFormat: "RGBA8Unorm" }],
        depthAttachmentPixelFormat: "Depth32Float",
        vertexDescriptor: {
          layouts: [{ stride: 24 }],
          attributes: [{ format: "Float2" }, { format: "Float4", offset: 8 }],
        },
      });
      const depth = await MunimMetalkit.createDepthStencilState({
        depthCompareFunction: "Less",
        depthWriteEnabled: true,
      });
      // A quad covering x in [-1, 0]; instance 1 covers [0, 1]; instance 2 is behind instance 0.
      const [r, b] = [
        [1, 0, 0, 1],
        [0, 0, 1, 1],
      ];
      const quad = (color: number[]) =>
        new Float32Array(
          [
            [-1, -1],
            [0, -1],
            [0, 1],
            [-1, 1],
          ].flatMap((corner) => [...corner, ...color]),
        );
      const vertices = await MunimMetalkit.createBufferWithData(quad(r!));
      const blue = await MunimMetalkit.createBufferWithData(quad(b!));
      const indices = await MunimMetalkit.createBufferWithData(
        new Uint16Array([0, 1, 2, 0, 2, 3]),
      );
      const image = await target(8);
      const draw = (buffer: string, offsets: number[], count: number) => ({
        pipelineId: pipeline.id,
        depthStencilStateId: depth.id,
        buffers: [buffer],
        uniforms: new Float32Array(offsets),
        indexBufferId: indices.id,
        indexType: "UInt16" as const,
        instanceCount: count,
      });
      const result = await MunimMetalkit.renderPass({
        colorAttachments: [
          { textureId: image.id, clearColor: { red: 0, green: 1, blue: 0 } },
        ],
        depthAttachment: {},
        draws: [
          draw(vertices.id, [0, 0, 0.2, 0], 1),
          // Blue behind red on the left (hidden) and on the right (visible).
          draw(blue.id, [0, 0, 0.6, 0, 1, 0, 0.6, 0], 2),
        ],
      });
      expectNear(await pixel(image.id, 1, 4), [255, 0, 0, 255], 1, "left");
      expectNear(await pixel(image.id, 6, 4), [0, 0, 255, 255], 1, "right");
      await expectRejection(
        MunimMetalkit.renderPass({
          colorAttachments: [{ textureId: image.id }],
          draws: [draw(vertices.id, [0, 0, 0, 0], 1)],
        }),
        "ERR_INVALID_ARGUMENT",
      );
      return `gpu ${result.gpuTimeMs?.toFixed(3)} ms`;
    },
  );

  await check("MSAA resolve, blending, write mask", async () => {
    const image = await target(4);
    const msaa = await fullscreen({ sampleCount: 4 });
    const pass: Omit<RenderPass, "type"> = {
      sampleCount: 4,
      colorAttachments: [
        {
          textureId: image.id,
          clearColor: { red: 0, green: 0, blue: 1, alpha: 1 },
        },
      ],
    };
    // Half of the 4x4 target is outside the scissor and keeps the clear color.
    await MunimMetalkit.renderPass({
      ...pass,
      draws: [{ pipelineId: msaa.id, scissorRect: { width: 2, height: 4 } }],
    });
    expectNear(await pixel(image.id, 0, 0), [255, 128, 0, 128], 1, "resolved");
    expectNear(await pixel(image.id, 3, 0), [0, 0, 255, 255], 1, "scissored");
    const blended = await fullscreen({
      colorAttachments: [
        { pixelFormat: "RGBA8Unorm", isBlendingEnabled: true },
      ],
    });
    const masked = await fullscreen({
      colorAttachments: [
        { pixelFormat: "RGBA8Unorm", writeMask: ["Red", "Alpha"] },
      ],
    });
    const color = {
      textureId: image.id,
      clearColor: { red: 0, green: 0, blue: 1 },
    };
    await MunimMetalkit.renderPass({
      colorAttachments: [color],
      draws: [{ pipelineId: blended.id }],
    });
    expectNear(await pixel(image.id, 1, 1), [128, 64, 128, 255], 2, "blended");
    await MunimMetalkit.renderPass({
      colorAttachments: [color],
      draws: [{ pipelineId: masked.id }],
    });
    expectNear(await pixel(image.id, 1, 1), [255, 0, 255, 128], 1, "masked");
    return "4x resolve, source-over, red+alpha mask";
  });

  await check("stencil test", async () => {
    const image = await target(4);
    const pipeline = await fullscreen({
      stencilAttachmentPixelFormat: "Stencil8",
    });
    const write = await MunimMetalkit.createDepthStencilState({
      frontFaceStencil: { depthStencilPassOperation: "Replace" },
    });
    const test = await MunimMetalkit.createDepthStencilState({
      frontFaceStencil: { compareFunction: "Equal" },
    });
    const none = await fullscreen({
      stencilAttachmentPixelFormat: "Stencil8",
      colorAttachments: [{ pixelFormat: "RGBA8Unorm", writeMask: "None" }],
    });
    await MunimMetalkit.renderPass({
      colorAttachments: [{ textureId: image.id }],
      stencilAttachment: {},
      draws: [
        {
          pipelineId: none.id,
          depthStencilStateId: write.id,
          stencilReference: 1,
          scissorRect: { width: 2, height: 4 },
        },
        {
          pipelineId: pipeline.id,
          depthStencilStateId: test.id,
          stencilReference: 1,
        },
      ],
    });
    expectNear(await pixel(image.id, 0, 0), [255, 128, 0, 128], 1, "inside");
    expectNear(await pixel(image.id, 3, 0), [0, 0, 0, 255], 1, "outside");
    return "drawn only where the stencil is 1";
  });

  await check("mesh shader pipeline", async () => {
    const descriptor = {
      libraryId: render,
      meshFunction: "quad_mesh",
      fragmentFunction: "green_fragment",
      colorAttachments: [{ pixelFormat: "RGBA8Unorm" as const }],
    };
    if (!caps.meshShaders) {
      return expectRejection(
        MunimMetalkit.createRenderPipelineState(descriptor),
        "ERR_UNSUPPORTED",
      );
    }
    const pipeline = await MunimMetalkit.createRenderPipelineState(descriptor);
    const image = await target(4);
    await MunimMetalkit.renderPass({
      colorAttachments: [{ textureId: image.id }],
      draws: [{ pipelineId: pipeline.id, meshThreadgroups: { width: 1 } }],
    });
    expectNear(await pixel(image.id, 0, 0), [0, 255, 0, 255], 0, "mesh");
    expectNear(await pixel(image.id, 3, 0), [0, 0, 0, 255], 0, "background");
    return "quad emitted by the mesh stage";
  });

  await check("sampler, texture view, mipmaps, exportTexture", async () => {
    const source = await MunimMetalkit.createTexture({
      width: 2,
      height: 2,
      pixelFormat: "RGBA8Unorm",
      mipmapLevelCount: 2,
      usage: ["ShaderRead", "RenderTarget"],
    });
    // prettier-ignore
    await MunimMetalkit.updateTexture(source.id, new Uint8Array([
      200, 0, 0, 255, 0, 200, 0, 255,
      0, 0, 200, 255, 0, 0, 0, 255,
    ]));
    await MunimMetalkit.blit([
      { type: "generateMipmaps", destinationId: source.id },
    ]);
    const mip = new Uint8Array(
      await MunimMetalkit.readTexture(source.id, undefined, { mipmapLevel: 1 }),
    );
    expectNear(mip, [50, 50, 50, 255], 1, "mip 1");
    const swapped = await MunimMetalkit.createTextureView({
      textureId: source.id,
      mipmapLevelCount: 1,
      swizzle: ["Green", "Red", "Blue", "One"],
    });
    const image = await target(2);
    const pipeline = await fullscreen({ fragmentFunction: "sample_fragment" });
    for (const [mode, expected] of [
      // u = 1.25: Repeat samples the left texel (red), ClampToEdge the right one (green).
      ["Repeat", [0, 200, 0, 255]],
      ["ClampToEdge", [200, 0, 0, 255]],
    ] as const) {
      const sampler = await MunimMetalkit.createSamplerState({
        addressModeU: mode,
      });
      await MunimMetalkit.renderPass({
        colorAttachments: [{ textureId: image.id }],
        draws: [
          {
            pipelineId: pipeline.id,
            textures: [swapped.id],
            samplers: [sampler.id],
          },
        ],
      });
      expectNear(await pixel(image.id, 0, 0), expected, 1, mode);
    }
    const shot = await MunimMetalkit.exportTexture(image.id);
    if (!shot.base64?.startsWith("iVBORw0KGgo")) throw new Error("not a PNG");
    return `${shot.width}x${shot.height} PNG`;
  });

  // Submissions

  const addOne = await MunimMetalkit.createComputePipelineState(
    compute,
    "add_one",
    { supportIndirectCommandBuffers: true },
  );

  await check(
    "submitPasses: several passes, timestamps, threadgroup memory",
    async () => {
      const buffer = await MunimMetalkit.createBufferWithData(
        new Float32Array([1, 2, 3, 4, 0, 0, 0, 0]),
      );
      const copy = await MunimMetalkit.createBuffer({ length: 32 });
      const sum = await MunimMetalkit.createComputePipelineState(
        compute,
        "sum_group",
      );
      const result = await MunimMetalkit.submitPasses(
        [
          {
            type: "compute",
            label: "sum",
            steps: [
              {
                pipelineId: sum.id,
                buffers: [buffer.id],
                threadgroups: { width: 1 },
                threadsPerThreadgroup: { width: 4 },
                threadgroupMemoryLengths: [16],
              },
            ],
          },
          {
            type: "blit",
            operations: [
              { type: "fillBuffer", destinationId: copy.id, value: 0 },
              {
                type: "copyBuffer",
                sourceId: buffer.id,
                sourceOffset: 12,
                destinationId: copy.id,
                size: 8,
              },
            ],
          },
        ],
        { profile: caps.gpuTimestamps },
      );
      expectNear(await floats(copy.id), [4, 10, 0, 0, 0, 0, 0, 0], 0, "copy");
      const [first] = result.passes;
      if (first?.label !== "sum") throw new Error(JSON.stringify(result));
      if (caps.gpuTimestamps) {
        const time = first.gpuTimeMs;
        if (
          time === null ||
          !(time > 0) ||
          !(time <= result.gpuTimeMs! * 1.5)
        ) {
          throw new Error(`pass ${time} ms of ${result.gpuTimeMs} ms`);
        }
      }
      return result.passes
        .map((pass) => `${pass.type} ${pass.gpuTimeMs?.toFixed(4) ?? "-"} ms`)
        .join(", ");
    },
  );

  await check("indirect dispatch and draw arguments", async () => {
    const buffer = await MunimMetalkit.createBuffer({ length: 16 });
    const groups = await MunimMetalkit.createBufferWithData(
      new Uint32Array([0, 2, 1, 1]),
    );
    await MunimMetalkit.dispatchComputeBatch([
      {
        pipelineId: addOne.id,
        buffers: [buffer.id],
        indirectBufferId: groups.id,
        indirectBufferOffset: 4,
        threadsPerThreadgroup: { width: 1 },
      },
    ]);
    expectNear(await floats(buffer.id), [1, 1, 0, 0], 0, "two threads");
    const image = await target(2);
    const pipeline = await fullscreen();
    // MTLDrawPrimitivesIndirectArguments: vertexCount, instanceCount, vertexStart, baseInstance.
    const args = await MunimMetalkit.createBufferWithData(
      new Uint32Array([3, 1, 0, 0]),
    );
    await MunimMetalkit.renderPass({
      colorAttachments: [{ textureId: image.id }],
      draws: [{ pipelineId: pipeline.id, indirectBufferId: args.id }],
    });
    expectNear(await pixel(image.id, 1, 1), [255, 128, 0, 128], 1, "draw");
    return "counts read from buffers";
  });

  await check("indirect command buffers (compute and render)", async () => {
    const buffer = await MunimMetalkit.createBuffer({ length: 16 });
    const command = {
      pipelineId: addOne.id,
      buffers: [buffer.id],
      threads: { width: 4 },
    };
    const commands = await MunimMetalkit.createIndirectCommandBuffer({
      type: "Compute",
      commands: [command, command, { ...command, threads: { width: 1 } }],
    });
    await MunimMetalkit.submitPasses([
      {
        type: "compute",
        steps: [{ indirectCommandBufferId: commands.id, repeatCount: 2 }],
      },
    ]);
    expectNear(await floats(buffer.id), [6, 4, 4, 4], 0, "replayed twice");
    const pipeline = await fullscreen({ supportIndirectCommandBuffers: true });
    const draws = await MunimMetalkit.createIndirectCommandBuffer({
      type: "Render",
      commands: [{ pipelineId: pipeline.id, vertexCount: 3 }],
    });
    const image = await target(2);
    await MunimMetalkit.renderPass({
      colorAttachments: [{ textureId: image.id }],
      draws: [{ indirectCommandBufferId: draws.id }],
    });
    expectNear(await pixel(image.id, 1, 1), [255, 128, 0, 128], 1, "draw");
    return "3 dispatches x 2, 1 draw";
  });

  await check("shared events order CPU and GPU", async () => {
    const event = await MunimMetalkit.createSharedEvent();
    const buffer = await MunimMetalkit.createBuffer({ length: 4 });
    let finished = false;
    const work = MunimMetalkit.submitPasses(
      [
        {
          type: "compute",
          steps: [
            {
              pipelineId: addOne.id,
              buffers: [buffer.id],
              threads: { width: 1 },
            },
          ],
        },
      ],
      {
        waitFor: [{ eventId: event.id, value: 1 }],
        signal: [{ eventId: event.id, value: 2 }],
      },
    ).then(() => (finished = true));
    if (await MunimMetalkit.waitForSharedEvent(event.id, 2, 100)) {
      throw new Error("the GPU did not wait");
    }
    if (finished) throw new Error("finished before the signal");
    await MunimMetalkit.signalSharedEvent(event.id, 1);
    if (!(await MunimMetalkit.waitForSharedEvent(event.id, 2, 5000))) {
      throw new Error("no signal from the GPU");
    }
    await work;
    expectNear(await floats(buffer.id), [1], 0, "result");
    return `value ${await MunimMetalkit.getSharedEventValue(event.id)}`;
  });

  // Memory

  await check("heap suballocation", async () => {
    const texture = {
      width: 64,
      height: 64,
      pixelFormat: "RGBA8Unorm",
    } as const;
    const heap = await MunimMetalkit.createHeap({
      storageMode: "Shared",
      textures: [texture],
      buffers: [{ length: 1024 }],
    });
    const inHeap = await MunimMetalkit.createTexture({
      ...texture,
      heapId: heap.id,
    });
    const buffer = await MunimMetalkit.createBuffer({
      length: 1024,
      heapId: heap.id,
    });
    const data = new Uint8Array(64 * 64 * 4).map((_, i) => i % 251);
    await MunimMetalkit.updateTexture(inHeap.id, data);
    await MunimMetalkit.blit([
      { type: "fillBuffer", destinationId: buffer.id, value: 7 },
    ]);
    expectNear(
      new Uint8Array(await MunimMetalkit.readTexture(inHeap.id)).slice(0, 64),
      data.slice(0, 64),
      0,
      "texture",
    );
    const used = (await MunimMetalkit.getHeapInfo(heap.id)).usedSize;
    if (used < 16384 + 1024 || used > heap.size)
      throw new Error(`used ${used}`);
    await expectRejection(
      MunimMetalkit.createBuffer({ length: heap.size, heapId: heap.id }),
      "ERR_GPU",
    );
    return `${used} of ${heap.size} bytes used`;
  });

  await check("argument buffer", async () => {
    const image = await MunimMetalkit.createTexture({
      width: 1,
      height: 1,
      pixelFormat: "R32Float",
    });
    await MunimMetalkit.updateTexture(image.id, new Float32Array([0.5]));
    const input = await MunimMetalkit.createBufferWithData(
      new Float32Array([9, 1, 2]),
    );
    const output = await MunimMetalkit.createBuffer({ length: 8 });
    const sampler = await MunimMetalkit.createSamplerState({});
    const entries = [
      { bufferId: output.id },
      { bufferId: input.id, offset: 4, readOnly: true },
      { textureId: image.id },
      { samplerId: sampler.id },
    ];
    if (!caps.argumentBuffers) {
      return expectRejection(
        MunimMetalkit.createArgumentBuffer(entries),
        "ERR_UNSUPPORTED",
      );
    }
    const args = await MunimMetalkit.createArgumentBuffer(entries);
    const pipeline = await MunimMetalkit.createComputePipelineState(
      compute,
      "from_arguments",
    );
    await MunimMetalkit.dispatchCompute(
      pipeline.id,
      [args.id],
      { width: 1 },
      {
        threadsPerThreadgroup: { width: 2 },
      },
    );
    expectNear(await floats(output.id), [51, 52], 0.001, "output");
    return "pointer, offset pointer, texture, sampler";
  });

  await check("texture types: 3D, cube, ASTC, buffer-backed", async () => {
    const volume = await MunimMetalkit.createTexture({
      width: 2,
      height: 2,
      depth: 2,
      pixelFormat: "R8Unorm",
    });
    const texels = new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8]);
    await MunimMetalkit.updateTexture(volume.id, texels);
    expectNear(
      new Uint8Array(await MunimMetalkit.readTexture(volume.id)),
      texels,
      0,
      "3D",
    );
    const cube = await MunimMetalkit.createTexture({
      width: 1,
      height: 1,
      pixelFormat: "RG16Float",
      textureType: "Cube",
    });
    const face = new Uint8Array([1, 2, 3, 4]);
    await MunimMetalkit.updateTexture(cube.id, face, undefined, { slice: 5 });
    expectNear(
      new Uint8Array(
        await MunimMetalkit.readTexture(cube.id, undefined, { slice: 5 }),
      ),
      face,
      0,
      "cube face",
    );
    const read = await MunimMetalkit.createComputePipelineState(
      compute,
      "sample_texture",
    );
    const out = await MunimMetalkit.createBuffer({ length: 32 });
    const readTwo = async (textureId: string) => {
      await MunimMetalkit.dispatchComputeBatch([
        {
          pipelineId: read.id,
          buffers: [out.id],
          textures: [textureId],
          threads: { width: 2 },
        },
      ]);
      return floats(out.id);
    };
    // An ASTC void-extent block is one color: here (1, 0.5, 0, 1) as four UNORM16.
    const astc = await MunimMetalkit.createTexture({
      width: 4,
      height: 4,
      pixelFormat: "ASTC_4x4_LDR",
    });
    // prettier-ignore
    await MunimMetalkit.updateTexture(astc.id, new Uint8Array([
      0xfc, 0xfd, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
      0xff, 0xff, 0x00, 0x80, 0x00, 0x00, 0xff, 0xff,
    ]));
    expectNear(
      await readTwo(astc.id),
      [1, 0.5, 0, 1, 1, 0.5, 0, 1],
      0.01,
      "ASTC",
    );
    const memory = await MunimMetalkit.createBufferWithData(
      new Uint8Array([
        255,
        0,
        0,
        255,
        0,
        255,
        0,
        255,
        ...new Array(248).fill(0),
      ]),
    );
    const linear = await MunimMetalkit.createTexture({
      width: 2,
      height: 1,
      pixelFormat: "RGBA8Unorm",
      bufferId: memory.id,
    });
    expectNear(await readTwo(linear.id), [1, 0, 0, 1, 0, 1, 0, 1], 0, "linear");
    return "3D, cube face, ASTC block, zero-copy linear texture";
  });

  await check("texture buffer", async () => {
    const memory = await MunimMetalkit.createBufferWithData(
      new Float32Array(64).map((_, i) => i),
    );
    const texture = await MunimMetalkit.createTexture({
      width: 16,
      height: 1,
      pixelFormat: "RGBA32Float",
      textureType: "TextureBuffer",
      bufferId: memory.id,
    });
    const library = await MunimMetalkit.createShaderLibrary(`${HEADER}
      kernel void read_texels(texture_buffer<float> image [[texture(0)]],
                              device float4 *out [[buffer(0)]],
                              uint id [[thread_position_in_grid]]) {
        out[id] = image.read(id + 1);
      }`);
    const pipeline = await MunimMetalkit.createComputePipelineState(
      library,
      "read_texels",
    );
    const out = await MunimMetalkit.createBuffer({ length: 32 });
    await MunimMetalkit.dispatchComputeBatch([
      {
        pipelineId: pipeline.id,
        buffers: [out.id],
        textures: [texture.id],
        threads: { width: 2 },
      },
    ]);
    expectNear(await floats(out.id), [4, 5, 6, 7, 8, 9, 10, 11], 0, "texels");
    return "RGBA32Float texels from a buffer";
  });

  // Ray tracing

  await check("ray tracing: triangles, refit, instances, boxes", async () => {
    // Two triangles: one at z = 0 around the origin, one at z = 1 around x = 10.
    // prettier-ignore
    const positions = new Float32Array([
      -1, -1, 0, 1, -1, 0, 0, 1, 0,
      9, -1, 1, 11, -1, 1, 10, 1, 1,
    ]);
    const vertices = await MunimMetalkit.createBufferWithData(positions);
    const geometry = {
      geometries: [{ vertexBufferId: vertices.id }],
      refittable: true,
    };
    if (!caps.raytracing) {
      return expectRejection(
        MunimMetalkit.createAccelerationStructure(geometry),
        "ERR_UNSUPPORTED",
      );
    }
    const library = await MunimMetalkit.createShaderLibrary(TRACE_SHADER);
    const origins = await MunimMetalkit.createBufferWithData(
      new Float32Array([0, 0, 0, 0, 10, 0, 0, 0, 5, 0, 0, 0]),
    );
    const hits = await MunimMetalkit.createBuffer({ length: 24 });
    const trace = async (functionName: string, structure: string) => {
      const pipeline = await MunimMetalkit.createComputePipelineState(
        library,
        functionName,
      );
      await MunimMetalkit.dispatchComputeBatch([
        {
          pipelineId: pipeline.id,
          buffers: [structure, origins.id, hits.id],
          threads: { width: 3 },
        },
      ]);
      return floats(hits.id);
    };
    const mesh = await MunimMetalkit.createAccelerationStructure(geometry);
    expectNear(
      await trace("trace", mesh.id),
      [5, 0, 4, 1, -1, -1],
      1e-4,
      "hits",
    );

    positions[2] = positions[5] = positions[8] = 2; // first triangle to z = 2
    await MunimMetalkit.updateBuffer(vertices.id, positions);
    await MunimMetalkit.refitAccelerationStructure(mesh.id, geometry);
    expectNear(
      await trace("trace", mesh.id),
      [3, 0, 4, 1, -1, -1],
      1e-4,
      "refit",
    );

    const single = await MunimMetalkit.createAccelerationStructure({
      geometries: [{ vertexBufferId: vertices.id, triangleCount: 1 }],
    });
    const scene = await MunimMetalkit.createAccelerationStructure({
      instances: [
        { accelerationStructureId: single.id, userId: 7 },
        {
          accelerationStructureId: single.id,
          userId: 42,
          transform: [1, 0, 0, 0, 1, 0, 0, 0, 1, 5, 0, 1],
        },
      ],
    });
    expectNear(
      await trace("trace_instances", scene.id),
      [3, 7, -1, -1, 2, 42],
      1e-4,
      "instances",
    );
    const boxes = await MunimMetalkit.createBufferWithData(
      new Float32Array([4, -1, 0, 6, 1, 1, 9, -1, 0, 11, 1, 1]),
    );
    const boxed = await MunimMetalkit.createAccelerationStructure({
      geometries: [{ type: "BoundingBoxes", boundingBoxBufferId: boxes.id }],
    });
    expectNear(
      await trace("trace_boxes", boxed.id),
      [-1, -1, 1, 1, 1, 0],
      0,
      "boxes",
    );
    return `${single.builtSize} -> ${single.size} bytes compacted`;
  });

  // MetalFX

  const effectTextures = async () => {
    const make = (
      size: number,
      pixelFormat: MTLPixelFormat,
      storageMode: "Shared" | "Private" = "Private",
    ) =>
      MunimMetalkit.createTexture({
        width: size,
        height: size,
        pixelFormat,
        storageMode,
        usage: ["ShaderRead", "ShaderWrite", "RenderTarget"],
      });
    const [color, motion, output, full, previous] = await Promise.all([
      make(64, "RGBA16Float"),
      make(64, "RG16Float"),
      make(128, "RGBA16Float"),
      make(128, "RGBA16Float"),
      make(128, "RGBA16Float"),
    ]);
    const depth = await MunimMetalkit.createTexture({
      width: 64,
      height: 64,
      pixelFormat: "Depth32Float",
      usage: ["ShaderRead", "RenderTarget"],
    });
    const clear = (
      textureId: string,
      red: number,
      green: number,
      blue: number,
    ): RenderPass => ({
      type: "render",
      colorAttachments: [
        { textureId, clearColor: { red, green, blue, alpha: 1 } },
      ],
    });
    await MunimMetalkit.submitPasses([
      clear(color.id, 0.8, 0.4, 0.2),
      clear(motion.id, 0, 0, 0),
      clear(full.id, 0.8, 0.4, 0.2),
      clear(previous.id, 0.8, 0.4, 0.2),
      {
        type: "render",
        depthAttachment: { textureId: depth.id, clearDepth: 0.5 },
      },
    ]);
    return { color, motion, output, full, previous, depth };
  };
  const statistics = async (textureId: string) =>
    (await MunimMetalkit.getImageStatistics(textureId)).mean.slice(0, 3);

  for (const [type, supported] of [
    ["SpatialScaler", caps.metalFXSpatial],
    ["TemporalScaler", caps.metalFXTemporal],
    ["TemporalDenoisedScaler", caps.metalFXDenoisedScaling],
    ["FrameInterpolator", caps.metalFXFrameInterpolation],
  ] as const) {
    await check(`MetalFX ${type}`, async () => {
      const size = {
        inputWidth: 64,
        inputHeight: 64,
        outputWidth: 128,
        outputHeight: 128,
      };
      if (!supported) {
        return expectRejection(
          MunimMetalkit.createMetalFXEffect({ type, ...size }),
          "ERR_UNSUPPORTED",
        );
      }
      const textures = await effectTextures();
      const effect = await MunimMetalkit.createMetalFXEffect({ type, ...size });
      const inputs = {
        effectId: effect.id,
        colorTextureId:
          type === "FrameInterpolator" ? textures.full.id : textures.color.id,
        previousColorTextureId: textures.previous.id,
        depthTextureId: textures.depth.id,
        motionTextureId: textures.motion.id,
        outputTextureId: textures.output.id,
      };
      if (type === "TemporalDenoisedScaler") {
        const guide = async (
          pixelFormat: MTLPixelFormat,
          clearColor: { red: number; green: number; blue: number },
        ) => {
          const texture = await MunimMetalkit.createTexture({
            width: 64,
            height: 64,
            pixelFormat,
            storageMode: "Private",
            usage: ["ShaderRead", "RenderTarget"],
          });
          await MunimMetalkit.renderPass({
            colorAttachments: [{ textureId: texture.id, clearColor }],
          });
          return texture.id;
        };
        Object.assign(inputs, {
          diffuseAlbedoTextureId: await guide("RGBA8Unorm", {
            red: 0.8,
            green: 0.4,
            blue: 0.2,
          }),
          specularAlbedoTextureId: await guide("RGBA8Unorm", {
            red: 0,
            green: 0,
            blue: 0,
          }),
          normalTextureId: await guide("RGBA16Float", {
            red: 0,
            green: 0,
            blue: 1,
          }),
          roughnessTextureId: await guide("R8Unorm", {
            red: 1,
            green: 0,
            blue: 0,
          }),
        });
      }
      await MunimMetalkit.applyMetalFXEffect({ ...inputs, reset: true });
      for (let frame = 0; frame < 3; frame++) {
        await MunimMetalkit.applyMetalFXEffect(inputs);
      }
      const mean = await statistics(textures.output.id);
      // A constant image stays constant through any of the effects.
      expectNear(mean, [0.8, 0.4, 0.2], 0.05, "mean color");
      await MunimMetalkit.releaseMetalFXEffect(effect.id);
      return `mean ${mean.map((v) => v.toFixed(3)).join(", ")}`;
    });
  }

  // Metal 4

  await check("tensors and Metal 4 dispatch", async () => {
    const descriptor = {
      dimensions: [3, 2],
      data: new Float32Array([1, 2, 3, 4, 5, 6]),
    };
    if (!caps.tensors) {
      return expectRejection(
        MunimMetalkit.createTensor(descriptor),
        "ERR_UNSUPPORTED",
      );
    }
    const tensor = await MunimMetalkit.createTensor(descriptor);
    await MunimMetalkit.updateTensor(tensor.id, new Float32Array([50]), {
      origin: [1, 1],
      dimensions: [1, 1],
    });
    const library = await MunimMetalkit.createShaderLibrary(TENSOR_SHADER, {
      languageVersion: "4.0",
      compiler: "metal4",
    });
    const pipeline = await MunimMetalkit.createComputePipelineState(
      library,
      "double_tensor",
      { compiler: "metal4" },
    );
    const buffer = await MunimMetalkit.createBuffer({ length: 8 });
    const result = await MunimMetalkit.dispatchMetal4([
      {
        pipelineId: pipeline.id,
        buffers: [tensor.id],
        threads: { width: 3, height: 2 },
        repeatCount: 2,
      },
      { pipelineId: addOne.id, buffers: [buffer.id], threads: { width: 2 } },
      { pipelineId: addOne.id, buffers: [buffer.id], threads: { width: 1 } },
    ]);
    expectNear(
      new Float32Array(await MunimMetalkit.readTensor(tensor.id)),
      [4, 8, 12, 16, 200, 24],
      0,
      "tensor",
    );
    expectNear(
      new Float32Array(
        await MunimMetalkit.readTensor(tensor.id, {
          origin: [1, 0],
          dimensions: [2, 2],
        }),
      ),
      [8, 12, 200, 24],
      0,
      "slice",
    );
    expectNear(await floats(buffer.id), [2, 1], 0, "ordered steps");
    if (result.dispatchCount !== 4) throw new Error(JSON.stringify(result));
    await expectRejection(
      MunimMetalkit.createMachineLearningPipelineState({
        libraryId: library,
        functionName: "missing",
      }),
      "ERR_INVALID_ARGUMENT",
    );
    return `4 dispatches, gpu ${result.gpuTimeMs?.toFixed(3)} ms`;
  });

  // Metal Performance Shaders

  await check("MPS image filters, statistics, histogram", async () => {
    if (!caps.performanceShaders) return "not supported here";
    const usage = ["ShaderRead", "ShaderWrite"] as TextureUsage[];
    const source = await target(8, "RGBA8Unorm", usage);
    const output = await target(8, "RGBA8Unorm", usage);
    // Left half white, right half black.
    const data = new Uint8Array(8 * 8 * 4);
    for (let i = 0; i < 64; i++) {
      data.fill(i % 8 < 4 ? 255 : 0, i * 4, i * 4 + 3);
      data[i * 4 + 3] = 255;
    }
    await MunimMetalkit.updateTexture(source.id, data);
    const textures = {
      sourceTextureId: source.id,
      destinationTextureId: output.id,
    };
    await MunimMetalkit.applyImageFilter({
      filter: "Box",
      kernelWidth: 3,
      edgeMode: "Clamp",
      ...textures,
    });
    const row = new Uint8Array(
      await MunimMetalkit.readTexture(output.id, { y: 4, height: 1 }),
    ).filter((_, i) => i % 4 === 0);
    expectNear(row, [255, 255, 255, 170, 85, 0, 0, 0], 2, "box blur");
    await MunimMetalkit.applyImageFilter({
      filter: "Convolution",
      weights: [0, 0, 0, 0, 0.5, 0, 0, 0, 0],
      ...textures,
    });
    expectNear(
      (await pixel(output.id, 0, 0)).slice(0, 3),
      [128, 128, 128],
      1,
      "convolution",
    );
    for (const filter of [
      "GaussianBlur",
      "Median",
      "Sobel",
      "Dilate",
      "Erode",
      "ThresholdBinary",
    ] as const) {
      await MunimMetalkit.applyImageFilter({ filter, ...textures });
    }
    const small = await target(4, "RGBA8Unorm", usage);
    await MunimMetalkit.applyImageFilter({
      filter: "BilinearScale",
      sourceTextureId: source.id,
      destinationTextureId: small.id,
    });
    expectNear(await pixel(small.id, 0, 0), [255, 255, 255, 255], 1, "scaled");
    const stats = await MunimMetalkit.getImageStatistics(source.id);
    expectNear(stats.mean.slice(0, 3), [0.5, 0.5, 0.5], 0.01, "mean");
    expectNear(stats.max.slice(0, 3), [1, 1, 1], 0.01, "max");
    expectNear(
      stats.variance.slice(0, 3),
      [0.25, 0.25, 0.25],
      0.01,
      "variance",
    );
    const histogram = await MunimMetalkit.getImageHistogram(source.id);
    if (histogram.red[0] !== 32 || histogram.red[255] !== 32) {
      throw new Error(`histogram ${histogram.red[0]} / ${histogram.red[255]}`);
    }
    await expectRejection(
      MunimMetalkit.applyImageFilter({
        filter: "Box",
        kernelWidth: 4,
        ...textures,
      }),
      "ERR_INVALID_ARGUMENT",
    );
    return "9 filters, mean 0.5, 32 + 32 pixels";
  });

  await check("MPS matrices and Fourier transform", async () => {
    if (!caps.performanceShaders) return "not supported here";
    const buffer = async (values: number[]) =>
      (await MunimMetalkit.createBufferWithData(new Float32Array(values))).id;
    const product = await buffer([0, 0, 0, 0]);
    await MunimMetalkit.multiplyMatrices({
      leftBufferId: await buffer([1, 2, 3, 4, 5, 6]),
      rightBufferId: await buffer([1, 2, 3, 4, 5, 6]),
      resultBufferId: product,
      rows: 2,
      columns: 2,
      innerDimension: 3,
    });
    expectNear(await floats(product), [22, 28, 49, 64], 1e-3, "2x3 * 3x2");
    const solution = await buffer([0, 0]);
    const system = {
      rightHandSideBufferId: await buffer([5, 10]),
      solutionBufferId: solution,
      order: 2,
    };
    await MunimMetalkit.solveLinearSystem({
      matrixBufferId: await buffer([2, 1, 1, 3]),
      ...system,
    });
    expectNear(await floats(solution), [1, 3], 1e-4, "solution");
    await expectRejection(
      MunimMetalkit.solveLinearSystem({
        matrixBufferId: await buffer([1, 1, 1, 1]),
        ...system,
      }),
      "ERR_INVALID_ARGUMENT",
    );
    if (Number.parseInt(caps.osVersion, 10) < 17) return "FFT needs iOS 17";
    // cos(2 pi n / 8) has its energy in bins 1 and 7.
    const signal = Array.from({ length: 8 }, (_, n) =>
      Math.cos((2 * Math.PI * n) / 8),
    );
    const input = await buffer(signal);
    const spectrum = await buffer(new Array(10).fill(0));
    await MunimMetalkit.fourierTransform({
      inputBufferId: input,
      outputBufferId: spectrum,
      shape: [8],
      transform: "RealToHermitean",
    });
    expectNear(
      await floats(spectrum),
      [0, 0, 4, 0, 0, 0, 0, 0, 0, 0],
      1e-3,
      "spectrum",
    );
    const back = await buffer(new Array(8).fill(0));
    await MunimMetalkit.fourierTransform({
      inputBufferId: spectrum,
      outputBufferId: back,
      shape: [8],
      transform: "HermiteanToReal",
    });
    expectNear(await floats(back), signal, 1e-3, "round trip");
    return "multiply, LU solve, FFT round trip";
  });

  // Meshes and scenes

  await check("mesh loading, meshId draws, renderScene", async () => {
    const bytes = new Uint8Array(OBJ_QUAD.length);
    for (let i = 0; i < bytes.length; i++) bytes[i] = OBJ_QUAD.charCodeAt(i);
    const mesh = await MunimMetalkit.loadMeshFromData(bytes, "obj");
    if (mesh.indexCount !== 6 || mesh.submeshes.length !== 1) {
      throw new Error(JSON.stringify(mesh));
    }
    expectNear(mesh.boundingBox!.max, [1, 1, 0], 1e-6, "bounding box");
    const library = await MunimMetalkit.createShaderLibrary(`${HEADER}
      ${MESH_VERTEX_MSL}
      vertex float4 mesh_vertex(uint vid [[vertex_id]],
                                const device MunimMeshVertex *vertices [[buffer(0)]]) {
        return float4(float3(vertices[vid].position) * 0.5, 1.0);
      }
      fragment float4 mesh_fragment() { return float4(1.0, 0.5, 0.0, 1.0); }`);
    const pipeline = await MunimMetalkit.createRenderPipelineState({
      libraryId: library,
      vertexFunction: "mesh_vertex",
      fragmentFunction: "mesh_fragment",
      colorAttachments: [{ pixelFormat: "RGBA8Unorm" }],
    });
    const image = await target(8);
    const draw: DrawCall = { pipelineId: pipeline.id, meshId: mesh.id };
    await MunimMetalkit.renderPass({
      colorAttachments: [{ textureId: image.id }],
      draws: [draw],
    });
    expectNear(await pixel(image.id, 4, 4), ORANGE, 1, "inside");
    expectNear(await pixel(image.id, 0, 0), [0, 0, 0, 255], 0, "outside");

    // Ambient 0.25 + directional 0.5 facing the quad, on a (1, 0.5, 0) material without highlight.
    const gray = (value: number) => ({ red: value, green: value, blue: value });
    const scene = {
      textureId: image.id,
      scene: {
        meshes: [mesh],
        materials: [
          {
            diffuseColor: { red: 1, green: 0.5, blue: 0 },
            specularColor: gray(0),
          },
        ],
      },
      camera: { position: { x: 0, y: 0, z: 4 }, fov: 45 },
      lighting: {
        ambientColor: gray(0.25),
        directionalColor: gray(0.5),
        directionalDirection: { x: 0, y: 0, z: -1 },
      },
    };
    await MunimMetalkit.renderScene(scene);
    expectNear(await pixel(image.id, 4, 4), [191, 96, 0, 255], 2, "lit");
    expectNear(await pixel(image.id, 0, 0), [0, 0, 0, 255], 0, "background");
    await MunimMetalkit.renderScene({
      ...scene,
      lighting: {
        ambientColor: gray(0),
        directionalColor: gray(0),
        pointLights: [
          {
            position: { x: 0, y: 0, z: 2 },
            color: gray(1),
            attenuation: { constant: 0, linear: 0, quadratic: 1 },
          },
        ],
      },
    });
    // 1 / 2^2 at the center, a little less half a texel away from it.
    expectNear(await pixel(image.id, 4, 4), [62, 31, 0, 255], 4, "point light");
    await MunimMetalkit.releaseMesh(mesh.id);
    await expectRejection(
      MunimMetalkit.getBufferContents(mesh.vertexBuffers[0]!.id),
      "ERR_NOT_FOUND",
    );
    return "OBJ quad: draw, directional and point light";
  });

  // 2D canvas

  await check("2D canvas: shapes, styles, transforms, text", async () => {
    const canvas = await MunimMetalkit.createCanvas2D(32, 32);
    const red = { red: 1, green: 0, blue: 0, alpha: 1 };
    const blue = { red: 0, green: 0, blue: 1, alpha: 1 };
    const at = async (x: number, y: number) => {
      const c = await MunimMetalkit.getCanvas2DPixel(canvas.id, x, y);
      return [c.red, c.green, c.blue, c.alpha];
    };
    // Not awaited one by one: calls run in order.
    const calls = [
      MunimMetalkit.clearCanvas2D(canvas.id, {
        red: 1,
        green: 1,
        blue: 1,
        alpha: 1,
      }),
      MunimMetalkit.drawRectangle2D(
        canvas.id,
        { x: 2, y: 4, width: 8, height: 6 },
        { color: red },
      ),
      MunimMetalkit.saveCanvas2D(canvas.id),
      MunimMetalkit.translateCanvas2D(canvas.id, 16, 0),
      MunimMetalkit.drawCircle2D(
        canvas.id,
        { center: { x: 8, y: 8 }, radius: 5 },
        { color: blue },
      ),
      MunimMetalkit.restoreCanvas2D(canvas.id),
      MunimMetalkit.setLineStyle(canvas.id, { color: red, width: 2 }),
      MunimMetalkit.drawLine2D(canvas.id, { x: 0, y: 30 }, { x: 32, y: 30 }),
    ];
    await Promise.all(calls);
    expectNear(await at(2, 4), [1, 0, 0, 1], 0, "rectangle corner");
    expectNear(await at(2, 3), [1, 1, 1, 1], 0, "above the rectangle");
    expectNear(await at(24, 8), [0, 0, 1, 1], 0, "translated circle");
    expectNear(await at(16, 30), [1, 0, 0, 1], 0, "line");
    expectNear(await at(16, 20), [1, 1, 1, 1], 0, "background");
    const narrow = await MunimMetalkit.measureText2D("i", { fontSize: 20 });
    const wide = await MunimMetalkit.measureText2D("WWW\nW", { fontSize: 20 });
    if (
      !(wide.width > narrow.width * 3) ||
      !near(wide.height, narrow.height * 2, 0.01)
    ) {
      throw new Error(`text ${JSON.stringify([narrow, wide])}`);
    }
    await MunimMetalkit.clearCanvas2D(canvas.id);
    await MunimMetalkit.drawText2D(
      canvas.id,
      "M",
      { x: 16, y: 2 },
      {
        fontSize: 28,
        fontWeight: "900",
        alignment: "center",
        baseline: "top",
        color: red,
      },
    );
    const pixels = new Uint8Array(
      await MunimMetalkit.getCanvas2DData(canvas.id),
    );
    let ink = 0;
    let top = 32;
    for (let i = 0; i < pixels.length; i += 4) {
      if (pixels[i + 3]! > 128) {
        ink++;
        top = Math.min(top, Math.floor(i / 4 / 32));
      }
    }
    // Upright and inside the canvas: the letter starts below the top edge.
    if (ink < 100 || top < 3 || top > 14)
      throw new Error(`ink ${ink}, top ${top}`);
    return `text ink ${ink} px from row ${top}`;
  });

  await check(
    "2D canvas: layers, images, export, zero-copy texture",
    async () => {
      const canvas = await MunimMetalkit.createCanvas2D(4, 2, "RGBA8Unorm");
      const color = (red: number, green: number, blue: number, alpha = 1) => ({
        red,
        green,
        blue,
        alpha,
      });
      const at = async (x: number, y: number) => {
        const c = await MunimMetalkit.getCanvas2DPixel(canvas.id, x, y);
        return [c.red, c.green, c.blue, c.alpha];
      };
      await MunimMetalkit.clearCanvas2D(canvas.id, color(1, 0, 0));
      const layer = await MunimMetalkit.createDrawingLayer(canvas.id, "Top");
      await MunimMetalkit.setActiveLayer(canvas.id, layer.id);
      await MunimMetalkit.drawRectangle2D(
        canvas.id,
        { x: 0, y: 0, width: 2, height: 2 },
        { color: color(0, 0, 1) },
      );
      expectNear(await at(0, 0), [0, 0, 1, 1], 0, "layer on top");
      await MunimMetalkit.setLayerOpacity(canvas.id, layer.id, 0.5);
      expectNear(await at(0, 0), [0.5, 0, 0.5, 1], 0.01, "half opacity");
      await MunimMetalkit.toggleLayerVisibility(canvas.id, layer.id);
      expectNear(await at(0, 0), [1, 0, 0, 1], 0, "hidden");
      await MunimMetalkit.deleteDrawingLayer(canvas.id, layer.id);
      await MunimMetalkit.setCanvas2DPixel(canvas.id, 3, 0, color(0, 1, 0));

      // A shader sees the drawing without an upload.
      const read = await MunimMetalkit.createComputePipelineState(
        compute,
        "sample_texture",
      );
      const out = await MunimMetalkit.createBuffer({ length: 64 });
      await MunimMetalkit.dispatchComputeBatch([
        {
          pipelineId: read.id,
          buffers: [out.id],
          textures: [canvas.texture.id],
          threads: { width: 4 },
        },
      ]);
      expectNear(
        (await floats(out.id)).slice(8),
        [1, 0, 0, 1, 0, 1, 0, 1],
        0,
        "shader",
      );

      await MunimMetalkit.flipCanvas2D(canvas.id, true, false);
      expectNear(await at(0, 0), [0, 1, 0, 1], 0, "flipped");
      const png = await MunimMetalkit.exportCanvas2D(canvas.id, "png");
      const jpg = new Uint8Array(
        await MunimMetalkit.exportCanvas2D(canvas.id, "jpg"),
      );
      if (jpg[0] !== 0xff || jpg[1] !== 0xd8) throw new Error("not a JPEG");
      const copy = await MunimMetalkit.createCanvas2D(4, 4);
      await MunimMetalkit.importImageToCanvas2D(copy.id, png, { x: 0, y: 1 });
      const imported = await MunimMetalkit.getCanvas2DPixel(copy.id, 0, 1);
      expectNear([imported.green, imported.alpha], [1, 1], 0.02, "imported");
      await MunimMetalkit.cropCanvas2D(copy.id, {
        x: 0,
        y: 1,
        width: 2,
        height: 1,
      });
      const size = (await MunimMetalkit.getCanvas2DData(copy.id)).byteLength;
      if (size !== 8) throw new Error(`cropped to ${size} bytes`);
      await MunimMetalkit.drawImage2D(
        canvas.id,
        copy.texture.id,
        { x: 0, y: 0, width: 4, height: 2 },
        { x: 0, y: 0, width: 1, height: 1 },
      );
      expectNear(await at(3, 1), [0, 1, 0, 1], 0.02, "drawn image");
      await MunimMetalkit.compositeCanvas2D(
        canvas.id,
        copy.id,
        "destination-out",
      );
      expectNear((await at(0, 0)).slice(3), [0], 0, "erased");
      await MunimMetalkit.releaseCanvas2D(copy.id);
      return `PNG ${png.byteLength} bytes`;
    },
  );

  // Animations

  await check("native animation writes a buffer", async () => {
    const buffer = await MunimMetalkit.createBufferWithData(
      new Float32Array([-1, -1, -1]),
    );
    const animation = await MunimMetalkit.createAnimation({
      duration: 0.2,
      timingFunction: "EaseInEaseOut",
      target: { bufferId: buffer.id, offset: 4, from: [0, 10], to: [1, 20] },
    });
    await MunimMetalkit.setAnimationTime(animation.id, 0.1);
    expectNear(await floats(buffer.id), [-1, 0.5, 15], 1e-3, "halfway");
    await MunimMetalkit.setAnimationTime(animation.id, 0.05);
    const eased = (await floats(buffer.id))[1]!;
    if (!(eased > 0.05 && eased < 0.2)) throw new Error(`eased ${eased}`);
    await MunimMetalkit.startAnimation(animation.id);
    if (!(await MunimMetalkit.getAnimation(animation.id)).isRunning) {
      throw new Error("not running");
    }
    await sleep(500);
    const done = await MunimMetalkit.getAnimation(animation.id);
    if (done.isRunning || done.progress !== 1) {
      throw new Error(JSON.stringify(done));
    }
    expectNear(await floats(buffer.id), [-1, 1, 20], 0, "end");
    const forever = await MunimMetalkit.createAnimation({
      duration: 0.05,
      repeatCount: Infinity,
      autoreverses: true,
    });
    await MunimMetalkit.startAnimation(forever.id);
    await sleep(200);
    const state = await MunimMetalkit.getAnimation(forever.id);
    await MunimMetalkit.stopAnimation(forever.id);
    if (!state.isRunning || state.currentTime < 0.1) {
      throw new Error(JSON.stringify(state));
    }
    return `eased 0.25 -> ${eased.toFixed(3)}`;
  });

  await Promise.all(
    [render, compute].map((id) => MunimMetalkit.releaseShaderLibrary(id)),
  );
}
