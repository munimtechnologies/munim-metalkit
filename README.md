<!-- Banner Image -->

<p align="center">
  <a href="https://github.com/munimtechnologies/munim-metalkit">
    <img alt="Munim Technologies MetalKit" height="128" src="./.github/resources/banner.png?v=3">
    <h1 align="center">munim-metalkit</h1>
  </a>
</p>

<p align="center">
   <a aria-label="Package version" href="https://www.npmjs.com/package/munim-metalkit" target="_blank">
    <img alt="Package version" src="https://img.shields.io/npm/v/munim-metalkit.svg?style=flat-square&label=Version&labelColor=000000&color=0066CC" />
  </a>
  <a aria-label="Package is free to use" href="https://github.com/munimtechnologies/munim-metalkit/blob/master/LICENSE" target="_blank">
    <img alt="License: Apache-2.0" src="https://img.shields.io/badge/License-Apache%202.0-success.svg?style=flat-square&color=33CC12" target="_blank" />
  </a>
  <a aria-label="package downloads" href="https://www.npmtrends.com/munim-metalkit" target="_blank">
    <img alt="Downloads" src="https://img.shields.io/npm/dm/munim-metalkit.svg?style=flat-square&labelColor=gray&color=33CC12&label=Downloads" />
  </a>
  <a aria-label="total package downloads" href="https://www.npmjs.com/package/munim-metalkit" target="_blank">
    <img alt="Total Downloads" src="https://img.shields.io/npm/dt/munim-metalkit.svg?style=flat-square&labelColor=gray&color=0066CC&label=Total%20Downloads" />
  </a>
</p>

<p align="center">
  <a aria-label="try with expo" href="https://docs.expo.dev/"><b>Works with Expo</b></a>
&ensp;•&ensp;
  <a aria-label="documentation" href="https://github.com/munimtechnologies/munim-metalkit#readme">Read the Documentation</a>
&ensp;•&ensp;
  <a aria-label="report issues" href="https://github.com/munimtechnologies/munim-metalkit/issues">Report Issues</a>
</p>

<h6 align="center">Follow Munim Technologies</h6>
<p align="center">
  <a aria-label="Follow Munim Technologies on GitHub" href="https://github.com/munimtechnologies" target="_blank">
    <img alt="Munim Technologies on GitHub" src="https://img.shields.io/badge/GitHub-222222?style=for-the-badge&logo=github&logoColor=white" target="_blank" />
  </a>&nbsp;
  <a aria-label="Follow Munim Technologies on LinkedIn" href="https://linkedin.com/in/sheehanmunim" target="_blank">
    <img alt="Munim Technologies on LinkedIn" src="https://img.shields.io/badge/LinkedIn-0077B5?style=for-the-badge&logo=linkedin&logoColor=white" target="_blank" />
  </a>&nbsp;
  <a aria-label="Visit Munim Technologies Website" href="https://munimtech.com" target="_blank">
    <img alt="Munim Technologies Website" src="https://img.shields.io/badge/Website-0066CC?style=for-the-badge&logo=globe&logoColor=white" target="_blank" />
  </a>
</p>

## Introduction

**munim-metalkit** gives React Native and Expo apps Apple's Metal: compile Metal Shading Language at
runtime, run compute kernels, render offscreen, trace rays, upscale with MetalFX, use Metal 4 tensors
and Metal Performance Shaders, and host an `MTKView` that draws **your own shaders every display-link
frame without calling JavaScript**. Buffers can be mapped into JavaScript with no copy. Meshes, lit
scenes and a 2D canvas that draws into GPU memory are included. It is built on
[Nitro Modules](https://nitro.margelo.com) (a Swift HybridObject and a HybridView), so it works in bare
React Native apps and in Expo apps.

It is **iOS-only**. On Android and web every method rejects with `ERR_METAL_UNAVAILABLE`.

Requires React Native with the New Architecture, `react-native-nitro-modules` 0.37.2 or newer
(the bindings are generated with nitrogen 0.37.2), and iOS 16.4+. Tested with React Native 0.88.2
(Expo SDK 58). Expo is not required.

Building with Xcode 27: apps built with the iOS 27 SDK must adopt the UIScene lifecycle or they
crash at launch on iOS 27 (Apple TN3187). Expo SDK 58 does this for you; on Expo SDK 57 use
`["expo-build-properties", { "ios": { "enableSceneSupport": true } }]`. The module itself does not
use `UIScreen.main` or key-window lookups.

### Is this the right library?

| | munim-metalkit | [react-native-wgpu](https://github.com/wcandillon/react-native-webgpu) | [@shopify/react-native-skia](https://shopify.github.io/react-native-skia/) | [expo-gl](https://docs.expo.dev/versions/latest/sdk/gl-view/) |
| --- | --- | --- | --- | --- |
| API | Metal (MSL source, Metal objects by id) | WebGPU (WGSL) | Skia 2D + SkSL runtime effects | WebGL 1/2 (GLSL ES) |
| Platforms | iOS only | iOS, Android, web | iOS, Android, web | iOS, Android, web |
| Per-frame work | native display link, no JS per frame | JS (or worklet) encodes every frame | Reanimated/worklets drive uniforms | JS issues every GL call |
| GPU compute | yes (+ batches, per-frame view compute) | yes | no | no (WebGL) |
| Metal-only features | ray tracing, mesh shaders, MetalFX, Metal 4 tensors, Metal Performance Shaders | no | no | no |

Pick munim-metalkit when you target Apple platforms and want Metal itself (MSL, Metal-specific
features, no translation layer); pick react-native-wgpu when you need the same GPU code on Android.

## What works

| Area | API | iOS |
| --- | --- | --- |
| Device | `isMetalAvailable`, `getDeviceInfo`, `getMetalCapabilities` | Works |
| Buffers | `createBuffer`, `createBufferWithData`, `updateBuffer`, `getBufferContents`, `mapBuffer`, `releaseBuffer` | Works (Shared and Private storage) |
| Textures | `createTexture`, `createTextureView`, `updateTexture`, `readTexture`, `loadTextureFromURL`, `loadTextureFromData`, `generateMipmaps`, `exportTexture`, `releaseTexture` | Works: 1D, 2D, 3D, cube, arrays, multisample, buffer-backed; every iOS color format, ASTC / ETC2 / BC |
| Samplers, depth-stencil | `createSamplerState`, `createDepthStencilState` | Works |
| Memory | `createHeap`, `getHeapInfo`, `createArgumentBuffer` | Works; argument buffers need A13 |
| Synchronisation | `createSharedEvent`, `signalSharedEvent`, `waitForSharedEvent`, `getSharedEventValue` | Works |
| Shaders | `createShaderLibrary` (macros, language version up to 4.1, math mode), `createShaderLibraryFromData`, `loadShaderLibrary`, `getFunctionConstants` | Works, compiler errors are reported |
| Compute | `createComputePipelineState` (function constants, archives), `dispatchCompute`, `dispatchComputeBatch` | Works |
| Render pipelines | `createRenderPipelineState` (vertex descriptors, blending, write masks, MSAA, mesh shaders) | Works; mesh shaders need A14 / M1 |
| Pipeline cache | `createBinaryArchive`, `serializeBinaryArchive` | Works |
| Passes | `submitPasses`, `renderPass`, `blit`, `createIndirectCommandBuffer` | Works: offscreen rendering, indirect draws and dispatches, per-pass GPU timestamps |
| Ray tracing | `createAccelerationStructure`, `refitAccelerationStructure` | Works where `raytracing` is reported |
| MetalFX | `createMetalFXEffect`, `applyMetalFXEffect`, view `renderScale` | Spatial and temporal upscaling; denoised upscaling and frame interpolation on iOS 26. Not in the Simulator |
| Metal 4 | `createTensor`, `updateTensor`, `readTensor`, `dispatchMetal4`, `compiler: "metal4"` | iOS 26, A14 / M1. Not in the Simulator |
| Metal 4 networks | `createMachineLearningPipelineState` | iOS 26. Needs your own `.mtlpackage`; not covered by the self-test |
| Performance Shaders | `applyImageFilter`, `getImageStatistics`, `getImageHistogram`, `multiplyMatrices`, `solveLinearSystem`, `fourierTransform` (iOS 17) | Works |
| Meshes | `createMesh`, `loadMeshFromURL`, `loadMeshFromData`, `updateMesh`, `releaseMesh` | Works: OBJ, PLY, STL, USD |
| Scenes | `setScene`, `updateCamera`, `updateLighting`, `renderScene`, view props `scene` / `camera` / `lighting` | Works: Blinn-Phong, material textures, 16 point and spot lights |
| Animations | `createAnimation`, `start/pause/stopAnimation`, `setAnimationTime`, `getAnimation`, view `onAnimationComplete` | Works: native clocks that write into a buffer every frame |
| 2D canvas | `createCanvas2D`, `draw*2D`, layers, styles, transforms, pixels, import and export | Works; `webp` export depends on the system |
| View | `<MunimMetalkitView>`: custom pipelines, indexed draws, per-frame compute, uniforms, samplers, scenes, screenshots | Works |
| View control | `startRendering`, `stopRendering`, `pauseRendering`, `resumeRendering`, `setNeedsDisplay`, `setPreferredFramesPerSecond`, `setClearColor`, `setDrawableSize` | Works (applies to every mounted view) |
| Screenshots, stats | `takeScreenshot`, `getPerformanceInfo` | Works |

Every `create...` has a `release...`. Resources of a module instance are also freed when JavaScript
reloads. On Android and web `isMetalAvailable()` is false, `mapBuffer` throws, the view is empty and
calls `onError`, and everything else rejects with `ERR_METAL_UNAVAILABLE`.

### Error codes

| Code | Meaning |
| --- | --- |
| `ERR_METAL_UNAVAILABLE` | No Metal device (Android, web). |
| `ERR_NOT_FOUND` | Unknown or already released resource id. |
| `ERR_INVALID_ARGUMENT` | Bad sizes, empty data, out-of-bounds regions, unknown enum strings. |
| `ERR_UNSUPPORTED` | This device, OS version or build does not have the feature. Check `getMetalCapabilities()` first. |
| `ERR_SHADER_COMPILATION` | MSL compile failure; the message contains the compiler log. |
| `ERR_GPU` | Metal failed to create an object or a command buffer reported an error. |

## Installation

`react-native-nitro-modules` is a peer dependency; install it next to the package.

React Native:

```sh
npm install munim-metalkit react-native-nitro-modules
cd ios && pod install
```

Expo (no config plugin needed; the module is autolinked during prebuild):

```sh
npx expo install munim-metalkit react-native-nitro-modules
npx expo prebuild   # or use a development build; Expo Go does not include this module
```

Nothing else to configure: the view's shader is compiled at runtime, so no `.metal` files or
`.metallib` need to be added to your app.

## Quick start: double an array on the GPU

```ts
import MunimMetalkit from "munim-metalkit";

const source = `
#include <metal_stdlib>
using namespace metal;
kernel void double_values(device const float *input [[buffer(0)]],
                          device float *output [[buffer(1)]],
                          constant uint &count [[buffer(2)]],
                          uint id [[thread_position_in_grid]]) {
  if (id >= count) { return; }
  output[id] = input[id] * 2.0;
}`;

const input = new Float32Array([1, 2, 3, 4]);
const library = await MunimMetalkit.createShaderLibrary(source);
const pipeline = await MunimMetalkit.createComputePipelineState(library, "double_values");
const inBuf = await MunimMetalkit.createBufferWithData(input);
const outBuf = await MunimMetalkit.createBuffer({ length: input.byteLength });
const countBuf = await MunimMetalkit.createBufferWithData(new Uint32Array([input.length]));

const { gpuTimeMs } = await MunimMetalkit.dispatchCompute(
  pipeline.id,
  [inBuf.id, outBuf.id, countBuf.id], // bound at [[buffer(0)]], [[buffer(1)]], [[buffer(2)]]
  { width: 1 }, // threadgroups
  { threadsPerThreadgroup: { width: 64 } }
);
const output = new Float32Array(await MunimMetalkit.getBufferContents(outBuf.id)); // [2, 4, 6, 8]
```

Binary arguments accept an `ArrayBuffer` or any typed array (SDK 55+ native ArrayBuffer support);
results come back as `ArrayBuffer`s.

## The view

```tsx
import { MunimMetalkitView, type MunimMetalkitViewRef } from "munim-metalkit";

const ref = useRef<MunimMetalkitViewRef>(null);

<MunimMetalkitView
  ref={ref}
  style={{ height: 240 }}
  clearColor={{ red: 0.1, green: 0.1, blue: 0.15, alpha: 1 }}
  onLoad={(e) => console.log("rendering on", e.nativeEvent.deviceName)}
  onRender={(e) => console.log(e.nativeEvent.fps, "fps")} // at most once per second
/>;

const shot = await ref.current?.takeScreenshot(); // { width, height, base64 }
const file = await ref.current?.takeScreenshot({ result: "file" }); // { width, height, uri }
```

`colorPixelFormat` must be a format `CAMetalLayer` can display: `BGRA8Unorm` (default),
`BGRA8Unorm_sRGB`, `RGBA8Unorm`, `RGBA8Unorm_sRGB`, `RGB10A2Unorm` or `RGBA16Float`. Other formats
are rejected through `onError` and the view keeps its current format.

Without `renderPipelineId` the view renders its built-in shader. To draw your own, see below.

## Custom shaders in the view

Give the view a render pipeline (and optionally a compute pipeline) plus the resources to bind. The
view then encodes every frame natively from its display link: compute pass, render pass, present.
JavaScript is not called per frame; animate with the built-in `MunimFrame` uniforms and change values
by writing mapped memory.

```tsx
import MunimMetalkit, {
  FULLSCREEN_TRIANGLE_MSL,
  MUNIM_FRAME_MSL,
  MunimMetalkitView,
} from "munim-metalkit";

const source = `${MUNIM_FRAME_MSL}
${FULLSCREEN_TRIANGLE_MSL}
struct Params { float4 tint; };

kernel void wave(texture2d<float, access::write> out [[texture(0)]],
                 constant MunimFrame &frame [[buffer(30)]],
                 uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= out.get_width() || gid.y >= out.get_height()) { return; }
  float2 uv = float2(gid) / float2(out.get_width(), out.get_height());
  out.write(float4(0.5 + 0.5 * sin(10.0 * uv.x + frame.time), uv, 1.0), gid);
}

fragment float4 shade(FullscreenOut in [[stage_in]],
                      texture2d<float> wave [[texture(0)]],
                      constant Params &params [[buffer(29)]]) {
  constexpr sampler s(filter::linear);
  return float4(wave.sample(s, in.uv).rgb * params.tint.rgb, 1.0);
}`;

const library = await MunimMetalkit.createShaderLibrary(source);
const render = await MunimMetalkit.createRenderPipelineState({
  libraryId: library,
  vertexFunction: "munim_fullscreen_vertex",
  fragmentFunction: "shade",
  colorAttachments: [{ pixelFormat: "BGRA8Unorm" }], // = the view's colorPixelFormat
});
const compute = await MunimMetalkit.createComputePipelineState(library, "wave");
const texture = await MunimMetalkit.createTexture({
  width: 256, height: 256, pixelFormat: "RGBA8Unorm",
  usage: ["ShaderRead", "ShaderWrite"], storageMode: "Private",
});
const params = await MunimMetalkit.createBufferWithData(new Float32Array([1, 1, 1, 1]));
const tint = new Float32Array(MunimMetalkit.mapBuffer(params.id)); // no copy

<MunimMetalkitView
  style={{ height: 240 }}
  preferredFramesPerSecond={0} // screen maximum (120 Hz on ProMotion)
  renderPipelineId={render.id}
  computePipelineId={compute.id}
  computeThreads={{ width: 256, height: 256 }}
  textures={[texture.id]}
  uniformBufferId={params.id}
  renderScale={0.5} // optional: render at half size, MetalFX-upscale to the drawable
/>;

tint.set([1, 0.6, 0.3, 1]); // the next frame uses it; no native call
```

Binding rules (all stages: vertex, fragment and the per-frame kernel):

| Binding | Index |
| --- | --- |
| `buffers[i]` | `[[buffer(i)]]`, i < 29 |
| `textures[i]` | `[[texture(i)]]`, i < 31 |
| `samplers[i]` | `[[sampler(i)]]`, i < 16 |
| `uniformBufferId` snapshot | `[[buffer(29)]]` (`UNIFORMS_INDEX`) |
| `MunimFrame` (`time`, `deltaTime`, `resolution`, `frameIndex`, `renderScale`; see `MUNIM_FRAME_MSL`) | `[[buffer(30)]]` (`FRAME_UNIFORMS_INDEX`) |

- The view draws `drawPrimitives(primitiveType, 0, vertexCount, instanceCount)` (defaults:
  `"Triangle"`, 3, 1), or the indices of `indexBufferId` when it is set. `FULLSCREEN_TRIANGLE_MSL` declares a vertex function covering the target with
  3 vertices.
- The pipeline must match the view: color attachment 0 = `colorPixelFormat`, `sampleCount` = the
  view's, depth/stencil format unset or equal to `depthStencilPixelFormat`. With a depth format the
  view tests `less` and writes depth; without one the pass has no depth attachment. A mismatch is
  reported once through `onError` (`ERR_INVALID_ARGUMENT`) and the view only clears (Metal would
  otherwise abort on a validation error).
- `computeThreads` defaults to one thread per render-target pixel. Dispatches use non-uniform
  threadgroups (exact grid) on Apple4+ GPUs; still bounds-check in kernels that write textures of a
  different size.
- `uniformBufferId` must be Shared. Up to 4 KB is copied into the command stream each frame; larger
  buffers are copied into a ring of three, so frames in flight (at most three) never see a
  half-written update.
- Bound resources are retained by the view, so releasing an id while it is bound is safe. Unknown
  ids are reported through `onError` (`ERR_NOT_FOUND`) and the view only clears.
- `renderScale` < 1 renders into a smaller texture and upscales it with a MetalFX spatial scaler.
  Where MetalFX is unavailable (Simulator, older GPUs) or with `sampleCount` > 1, `onError` reports
  `ERR_UNSUPPORTED` once and the view renders at full size. `getMetalCapabilities().metalFXSpatial`
  tells you in advance.
- On iPhone, more than 60 fps needs `CADisableMinimumFrameDurationOnPhone` = `true` in Info.plist
  (in Expo: `ios.infoPlist` in app.json). iPad ProMotion displays do not need it.

## Render passes and GPU submissions

`submitPasses` runs any mix of render, compute, blit, MetalFX and image filter passes in one command
buffer. `renderPass`, `blit`, `applyImageFilter` and `applyMetalFXEffect` are shorthands for one pass.

```ts
const image = await MunimMetalkit.createTexture({
  width: 512, height: 512, pixelFormat: "RGBA8Unorm", usage: ["RenderTarget", "ShaderRead"],
});
const pipeline = await MunimMetalkit.createRenderPipelineState({
  libraryId, vertexFunction: "vs", fragmentFunction: "fs", sampleCount: 4,
  colorAttachments: [{ pixelFormat: "RGBA8Unorm", isBlendingEnabled: true }],
  depthAttachmentPixelFormat: "Depth32Float",
  vertexDescriptor: {
    layouts: [{ stride: 24 }],
    attributes: [{ format: "Float3" }, { format: "Float3", offset: 12 }],
  },
});
const depth = await MunimMetalkit.createDepthStencilState({
  depthCompareFunction: "Less", depthWriteEnabled: true,
});

const { gpuTimeMs, passes } = await MunimMetalkit.submitPasses([
  { type: "compute", steps: [{ pipelineId: simulate.id, buffers: [points.id], threads: { width: 1000 } }] },
  {
    type: "render",
    sampleCount: 4, // transient multisample memory, resolved into the texture
    colorAttachments: [{ textureId: image.id, clearColor: { red: 0, green: 0, blue: 0 } }],
    depthAttachment: {}, // transient depth memory
    draws: [{
      pipelineId: pipeline.id, depthStencilStateId: depth.id,
      buffers: [points.id], indexBufferId: indices.id, instanceCount: 10,
      uniforms: new Float32Array(viewProjection), // [[buffer(29)]]
    }],
  },
], { profile: true }); // GPU time of every pass

const png = await MunimMetalkit.exportTexture(image.id); // { width, height, base64 }
```

- Bindings are those of the view: `buffers[i]` at `[[buffer(i)]]`, `textures[i]` at `[[texture(i)]]`,
  `samplers[i]` at `[[sampler(i)]]` and `uniforms` (bytes) at `[[buffer(29)]]`, in every stage.
- Ids, ranges and pipeline / attachment formats are checked before anything is encoded, so a mistake
  rejects with a message instead of aborting the app. What a shader reads through a wrong binding or a
  wrong index is not checked.
- Draws can be indexed, instanced, indirect (`indirectBufferId`), replayed from an indirect command
  buffer, a mesh (`meshId`), or a mesh-shader dispatch (`meshThreadgroups`). State such as
  `cullMode`, `viewport` or `depthStencilStateId` belongs to one draw and is not inherited.
- `waitFor` and `signal` order submissions with shared events.

### Ray tracing

```ts
const mesh = await MunimMetalkit.createAccelerationStructure({
  geometries: [{ vertexBufferId: vertices.id, indexBufferId: indices.id }],
});
const world = await MunimMetalkit.createAccelerationStructure({
  instances: [{ accelerationStructureId: mesh.id, userId: 7, transform: [1, 0, 0, 0, 1, 0, 0, 0, 1, 5, 0, 0] }],
});
// kernel void trace(instance_acceleration_structure world [[buffer(0)]], ...)
await MunimMetalkit.dispatchComputeBatch([
  { pipelineId: trace.id, buffers: [world.id, rays.id, hits.id], threads: { width: rayCount } },
]);
```

Pass `refittable: true` and call `refitAccelerationStructure` after moving vertices or instances.
Bounding boxes are intersected by your shader with `intersection_query`.

### MetalFX

`createMetalFXEffect` makes a `SpatialScaler`, `TemporalScaler`, `TemporalDenoisedScaler` or
`FrameInterpolator`; run it with `applyMetalFXEffect` or as a `"metalFX"` pass after the render pass
that produced its input. The output texture must be `Private` and usually needs the `ShaderWrite` and
`RenderTarget` usages. Temporal effects take depth, motion vectors and the frame's jitter; pass
`reset: true` on the first frame and after camera cuts.

### Metal 4

```ts
const tensor = await MunimMetalkit.createTensor({
  dimensions: [3, 2], data: new Float32Array([1, 2, 3, 4, 5, 6]), // innermost dimension first
});
const library = await MunimMetalkit.createShaderLibrary(source, { languageVersion: "4.0" });
// kernel void k(tensor<device float, dextents<int, 2>> t [[buffer(0)]], ...)
const kernel = await MunimMetalkit.createComputePipelineState(library, "k", { compiler: "metal4" });
await MunimMetalkit.dispatchMetal4([
  { pipelineId: kernel.id, buffers: [tensor.id], threads: { width: 3, height: 2 } },
]);
const result = new Float32Array(await MunimMetalkit.readTensor(tensor.id));
```

`dispatchMetal4` runs on an `MTL4CommandQueue`, handles residency and barriers between the steps, and
is the only way to bind tensors. It also runs networks: load an `.mtlpackage` with
`loadShaderLibrary(url)` and create a `createMachineLearningPipelineState`.

### Performance Shaders

```ts
await MunimMetalkit.applyImageFilter({
  filter: "GaussianBlur", sigma: 4, sourceTextureId: photo.id, destinationTextureId: blurred.id,
});
const { mean } = await MunimMetalkit.getImageStatistics(photo.id);
await MunimMetalkit.fourierTransform({
  inputBufferId: samples.id, outputBufferId: spectrum.id, shape: [1024], transform: "RealToHermitean",
});
```

### Function constants and pipeline archives

`constants: { scale: 2, useGamma: true }` sets a function's `[[function_constant(n)]]` values by name,
for compute and render pipelines. To skip compilation on the next launch, create pipelines with a
`binaryArchiveId` and save the archive:

```ts
const archive = await MunimMetalkit.createBinaryArchive("app.metalarchive"); // empty the first time
await MunimMetalkit.createComputePipelineState(library, "k", { binaryArchiveId: archive.id });
await MunimMetalkit.serializeBinaryArchive(archive.id, "app.metalarchive"); // caches directory
```

## Meshes, scenes, animations

```tsx
const mesh = await MunimMetalkit.loadMeshFromURL("file:///.../model.usdz");

<MunimMetalkitView
  style={{ height: 300 }}
  sampleCount={4}
  scene={{ meshes: [mesh], materials: [{ diffuseTexture: texture, shininess: 64 }] }}
  camera={{ position: { x: 0, y: 1, z: 4 }, fov: 45 }}
  lighting={{ directionalDirection: { x: 0, y: -1, z: -1 } }}
/>;
```

- Loaded meshes use the vertex layout `MESH_VERTEX_MSL` (position, normal, uv) and have one submesh
  per material. To draw one with your own pipeline, pass `meshId` in a draw.
- `scene` is drawn when the view has no `renderPipelineId`. `renderScene` draws one into a texture.
- Animations are native clocks with easing. With a `target` they write interpolated floats into a
  Shared buffer for every frame, e.g. the view's `uniformBufferId`:

```ts
const pulse = await MunimMetalkit.createAnimation({
  duration: 0.8, autoreverses: true, repeatCount: Infinity, timingFunction: "EaseInEaseOut",
  target: { bufferId: params.id, offset: 0, from: [1, 1, 1], to: [1, 0.5, 0.2] },
});
await MunimMetalkit.startAnimation(pulse.id);
```

## 2D canvas

```ts
const canvas = await MunimMetalkit.createCanvas2D(512, 512);
MunimMetalkit.clearCanvas2D(canvas.id, { red: 1, green: 1, blue: 1, alpha: 1 });
MunimMetalkit.drawCircle2D(canvas.id, { center: { x: 256, y: 256 }, radius: 100 },
  { color: { red: 1, green: 0, blue: 0, alpha: 1 } });
await MunimMetalkit.drawText2D(canvas.id, "Hello", { x: 256, y: 256 },
  { fontSize: 48, alignment: "center", baseline: "middle" });
// Use canvas.texture.id in a shader or a material: it is the canvas, not a copy.
const png = await MunimMetalkit.exportCanvas2D(canvas.id, "png");
```

Drawing is done by Core Graphics on the CPU, in call order, straight into the texture's memory.
Coordinates are pixels from the top-left corner. Layers have their own pixels, opacity and blend mode;
a canvas with several layers is recomposited after every call, so draw many shapes before adding layers.

## API notes

### Textures

- `createTexture({ width, height, pixelFormat, usage?, storageMode?, mipmapLevelCount?, arrayLength?, sampleCount?, depth? })`
  - `storageMode` defaults to `Shared` (Apple GPUs have unified memory). `Private` textures are
    uploaded and read through a blit. Depth and multisample textures are always `Private`.
  - `textureType` selects `1D`, `Cube`, `CubeArray` or `TextureBuffer`; `bufferId` uses a buffer's
    memory (linear textures), `heapId` a heap's.
  - `usage` accepts one value or an array (`ShaderRead`, `ShaderWrite`, `RenderTarget`, `PixelFormatView`).
- `updateTexture(id, data, region?, { bytesPerRow?, mipmapLevel?, slice? })` and
  `readTexture(id, region?, options?)` work on every single-sampled color texture. `slice` is the array
  slice or cube face; `z` and `depth` select a part of a 3D texture. Compressed formats take whole
  blocks.
- The three-component formats new in iOS 27 (`RGB32Float`, ...) are not offered: Metal aborts the
  process on GPUs that lack them and has no way to ask. Use `packed_float3` buffers.
- `loadTextureFromURL(url)` accepts `file://` and `http(s)://` URLs; `loadTextureFromData(bytes)`
  decodes PNG/JPEG/etc. Pass `{ srgb: true }` to decode as sRGB.
- `Depth24Unorm_Stencil8` does not exist on iOS and is rejected; use `Depth32Float_Stencil8`.

### Buffers

- Default storage is `StorageModeShared`; `StorageModePrivate` buffers are written/read via a blit.
- Zero-length data is rejected (Metal cannot create empty buffers); writes are bounds-checked.
- `mapBuffer(id)` returns an `ArrayBuffer` that **is** the Shared buffer's memory (Apple GPUs have
  unified memory): wrap it in a typed array to read GPU results or write inputs without a native call
  or a copy. The mapping keeps the `MTLBuffer` alive until it is garbage-collected. Writes are not
  synchronised with GPU work already running on that buffer: read results after the dispatch
  promise resolves, and use the view's `uniformBufferId` (snapshotted per frame) for per-frame data.
  Private buffers throw `ERR_INVALID_ARGUMENT`.
- `createBufferWithData` and `updateBuffer` copy a Shared buffer's bytes once, straight from the
  JavaScript ArrayBuffer into Metal memory, during the call.

### Compute

- `dispatchCompute(pipelineId, bufferIds, threadgroups, { threadsPerThreadgroup?, textures? })`
  binds `bufferIds[i]` at `[[buffer(i)]]` and `textures[i]` at `[[texture(i)]]`, waits for the GPU,
  and resolves with `{ gpuTimeMs, cpuTimeMs, threadgroups, threadsPerThreadgroup }`.
- `threadsPerThreadgroup` defaults to the pipeline's `threadExecutionWidth`.
- The promise settles from the command buffer's completion handler; no thread waits on the GPU.
- `dispatchComputeBatch(steps)` encodes many dispatches into one command buffer and resolves once
  with `{ gpuTimeMs, cpuTimeMs, dispatchCount }`. Steps run in order (later steps see earlier
  writes). Each step takes `pipelineId`, `buffers`, `textures`, exactly one of `threadgroups` or
  `threads` (an exact grid, non-uniform threadgroups), optional `threadsPerThreadgroup` and
  `repeatCount` (e.g. 100 simulation iterations in one call):

```ts
await MunimMetalkit.dispatchComputeBatch([
  { pipelineId: integrate.id, buffers: [particles.id], threads: { width: 10_000 }, repeatCount: 8 },
  { pipelineId: bin.id, buffers: [particles.id, grid.id], threads: { width: 10_000 } },
]);
```

### Capabilities

`getMetalCapabilities()` tells you what the device and OS support beyond the classic Metal API,
without throwing for missing features:

```ts
const caps = await MunimMetalkit.getMetalCapabilities();
// { osVersion: "27.0", compiledWithMetal4SDK: true, appleGPUFamily: 9, metal3: true, metal4: true,
//   mtl4CommandQueue: true, mtl4Compiler: true, tensors: true, residencySets: true, raytracing: true,
//   argumentBuffers: true, gpuTimestamps: true, performanceShaders: true, ... }
if (!caps.metal4) console.log(caps.unsupportedReason);
```

- `metal4` is `supportsFamily(.metal4)`: iOS 26+ on Apple A14 / M1 or newer. `mtl4CommandQueue`,
  `mtl4Compiler` and `tensors` are only probed when it is true, by actually creating an
  `MTL4CommandQueue`, an `MTL4Compiler` and a 4-element `MTLTensor` (once per process).
- `compiledWithMetal4SDK` is false when the app was built with an Xcode older than 26, and always
  false in the Simulator, whose SDK has no Metal 4 symbols. The probes are compiled behind
  `#if compiler(>=6.2)`, so the module still builds with Xcode 16.
- `residencySets` reports `MTLDevice.makeResidencySet` (iOS 18+). `appleGPUFamily` is the highest
  `MTLGPUFamily.appleN`; `getDeviceInfo().gpuFamilies` now also lists `apple10`/`apple11` on GPUs
  that have them.
- `metalFXSpatial`, `metalFXTemporal`, `metalFXDenoisedScaling` and `metalFXFrameInterpolation` report
  MetalFX support; `meshShaders` (Apple7+) and `nonUniformThreadgroups` (Apple4+) report GPU family
  features.
- The view and `submitPasses` use the classic `MTLCommandQueue`, which keeps resources resident
  automatically. Only `dispatchMetal4` uses the Metal 4 queue.

### Performance

`getPerformanceInfo()` returns the view's average frame interval, the GPU time of the last frame and
of the last compute dispatch, frames rendered, draw calls/triangles of the last frame, the device
name, `recommendedMaxWorkingSetSize`, `currentAllocatedSize`, and live resource counts.

## Example app

`example/` renders the built-in view, a GPU-driven custom-shader view (per-frame compute into a
texture, tint buttons that write mapped memory, a MetalFX 50% toggle) and a lit cube textured with a 2D
canvas. On launch it runs a self-test that computes known results with every feature above and compares
the numbers (`selftest.ts`, `gpuSelftest.ts`), and logs one line:

```
MUNIM_METALKIT_SELFTEST {"platform":"ios","passed":52,"failed":0,"checks":{...}}
```

"Run benchmark" times 4 MB uploads (`updateBuffer` Shared/Private, `mapBuffer`), 4 MB readbacks
and 200 awaited `dispatchCompute` calls against one `dispatchComputeBatch`, and logs
`MUNIM_METALKIT_BENCH {...}` (also written to `Documents/munim-metalkit-bench.json`).

The example is an npm workspace of the repository and uses the package from the repository root:

```sh
npm install                 # at the repository root
cd example
npx expo run:ios            # simulator
npx expo run:ios --device   # device (signing team is set in app.json)
npx expo run:android        # checks that every call rejects with ERR_METAL_UNAVAILABLE (7 checks)
```

## Upgrading from 2.x

3.x moves the native code from an Expo module (`expo-modules-core`) to Nitro Modules. The
JavaScript API is unchanged: the same exports, types, methods, props, events and error codes.

- Install the peer dependency `react-native-nitro-modules` (see [Installation](#installation)).
  `expo` is no longer a peer dependency; Expo apps keep working through prebuild autolinking.
- Rebuild the native app (`pod install` / `npx expo prebuild`).
- The default export is no longer an Expo `NativeModule` instance. It never emitted events; its
  `addListener`/`removeListener`/`removeAllListeners`/`emit`/`listenerCount` remain as no-ops.
- A `MunimMetalkitView` ref exposes `takeScreenshot()` and `renderFrame()` (the documented
  `MunimMetalkitViewRef`). On Android these now exist and reject with `ERR_METAL_UNAVAILABLE`.

## Migrating from 1.x

- `createComputePipelineState(functionName)` is now `createComputePipelineState(libraryId, functionName)`
  and resolves with an object (`{ id, threadExecutionWidth, ... }`) instead of a random id.
- `createRenderPipelineState` requires `libraryId` and `vertexFunction`.
- `takeScreenshot()` resolves with `{ width, height, base64 | uri }` instead of an empty array.
- Buffers and textures default to Shared storage (1.x defaulted to Private and then crashed on CPU access).
- Mesh, animation, scene and 2D canvas methods rejected with `ERR_NOT_IMPLEMENTED` in 2.0 to 3.1 and are implemented since.
- The `hello()`/`setValueAsync()` template leftovers and the module-level events were removed.
- Android and web no longer pretend to implement Metal.

## 👏 Contributing

We welcome contributions! Please see our [Contributing Guide](CONTRIBUTING.md) for details on how to submit pull requests, report issues, and contribute to the project.

## 📄 License

This project is licensed under the Apache License 2.0 - see the [LICENSE](LICENSE) file for details.

---

<a href="https://github.com/munimtechnologies/munim-metalkit">
  <img alt="Enjoying Munim Technologies? Star the repo on GitHub" src="./.github/resources/star-repo.svg" width="50%">
</a>
