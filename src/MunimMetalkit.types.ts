import type { Ref } from "react";
import type { StyleProp, ViewStyle } from "react-native";

import type {
  ComputePassStep,
  FunctionConstants,
  MTLIndexType,
  RGBA,
  TextureType,
} from "./gpu.types";

/**
 * Binary input accepted by the native module. Typed arrays (e.g. `Float32Array`) are passed
 * without re-packing; their `byteOffset`/`byteLength` are respected.
 */
export type BinaryData = ArrayBuffer | ArrayBufferView;

/**
 * Error codes used by rejected promises.
 * - `ERR_NOT_IMPLEMENTED`: no longer returned; every declared method is implemented since 3.2.
 * - `ERR_METAL_UNAVAILABLE`: no Metal device (Android, web, or an unsupported simulator).
 */
export type MunimMetalkitErrorCode =
  | "ERR_NOT_IMPLEMENTED"
  | "ERR_METAL_UNAVAILABLE"
  | "ERR_NOT_FOUND"
  | "ERR_INVALID_ARGUMENT"
  | "ERR_UNSUPPORTED"
  | "ERR_SHADER_COMPILATION"
  | "ERR_GPU";

// Core MetalKit Types
type ASTCBlock =
  | "4x4"
  | "5x4"
  | "5x5"
  | "6x5"
  | "6x6"
  | "8x5"
  | "8x6"
  | "8x8"
  | "10x5"
  | "10x6"
  | "10x8"
  | "10x10"
  | "12x10"
  | "12x12";

export type MTLPixelFormat =
  | "A8Unorm"
  | "R8Unorm"
  | "R8Unorm_sRGB"
  | "R8Snorm"
  | "R8Uint"
  | "R8Sint"
  | "R16Unorm"
  | "R16Snorm"
  | "R16Uint"
  | "R16Sint"
  | "R16Float"
  | "RG8Unorm"
  | "RG8Unorm_sRGB"
  | "RG8Snorm"
  | "RG8Uint"
  | "RG8Sint"
  | "B5G6R5Unorm"
  | "A1BGR5Unorm"
  | "ABGR4Unorm"
  | "BGR5A1Unorm"
  | "R32Uint"
  | "R32Sint"
  | "R32Float"
  | "RG16Unorm"
  | "RG16Snorm"
  | "RG16Uint"
  | "RG16Sint"
  | "RG16Float"
  | "RGBA8Unorm"
  | "RGBA8Unorm_sRGB"
  | "RGBA8Snorm"
  | "RGBA8Uint"
  | "RGBA8Sint"
  | "BGRA8Unorm"
  | "BGRA8Unorm_sRGB"
  | "RGB10A2Unorm"
  | "RGB10A2Uint"
  | "BGR10A2Unorm"
  | "RG11B10Float"
  | "RGB9E5Float"
  | "BGR10_XR"
  | "BGR10_XR_sRGB"
  | "BGRA10_XR"
  | "BGRA10_XR_sRGB"
  | "RG32Uint"
  | "RG32Sint"
  | "RG32Float"
  | "RGBA16Unorm"
  | "RGBA16Snorm"
  | "RGBA16Uint"
  | "RGBA16Sint"
  | "RGBA16Float"
  | "RGBA32Uint"
  | "RGBA32Sint"
  | "RGBA32Float"
  /** Block-compressed formats. BC needs `getMetalCapabilities().bcTextureCompression`. */
  | `ASTC_${ASTCBlock}_${"LDR" | "sRGB" | "HDR"}`
  | "ETC2_RGB8"
  | "ETC2_RGB8_sRGB"
  | "ETC2_RGB8A1"
  | "ETC2_RGB8A1_sRGB"
  | "EAC_R11Unorm"
  | "EAC_R11Snorm"
  | "EAC_RG11Unorm"
  | "EAC_RG11Snorm"
  | "EAC_RGBA8"
  | "EAC_RGBA8_sRGB"
  | `BC${1 | 2 | 3}_RGBA`
  | `BC${1 | 2 | 3}_RGBA_sRGB`
  | "BC4_RUnorm"
  | "BC4_RSnorm"
  | "BC5_RGUnorm"
  | "BC5_RGSnorm"
  | "BC6H_RGBFloat"
  | "BC6H_RGBUfloat"
  | "BC7_RGBAUnorm"
  | "BC7_RGBAUnorm_sRGB"
  | "Depth16Unorm"
  | "Depth32Float"
  | "Stencil8"
  /** Not available on iOS/tvOS; rejected with `ERR_UNSUPPORTED`. Use `Depth32Float_Stencil8`. */
  | "Depth24Unorm_Stencil8"
  | "Depth32Float_Stencil8"
  /** Disables the attachment (e.g. no depth buffer for the view). */
  | "Invalid";

export type MTLPrimitiveType =
  "Point" | "Line" | "LineStrip" | "Triangle" | "TriangleStrip";

export type MTLWinding = "Clockwise" | "CounterClockwise";

export type MTLCullMode = "None" | "Front" | "Back";

export type MTLFillMode = "Fill" | "Lines";

export type MTLBlendOperation =
  "Add" | "Subtract" | "ReverseSubtract" | "Min" | "Max";

export type MTLBlendFactor =
  | "Zero"
  | "One"
  | "SourceColor"
  | "OneMinusSourceColor"
  | "SourceAlpha"
  | "OneMinusSourceAlpha"
  | "DestinationColor"
  | "OneMinusDestinationColor"
  | "DestinationAlpha"
  | "OneMinusDestinationAlpha"
  | "BlendColor"
  | "OneMinusBlendColor"
  | "BlendAlpha"
  | "OneMinusBlendAlpha"
  | "SourceAlphaSaturated"
  | "Source1Color"
  | "OneMinusSource1Color"
  | "Source1Alpha"
  | "OneMinusSource1Alpha";

// Device

export type DeviceInfo = {
  name: string;
  /** Same as `maxThreadsPerThreadgroup.width` (kept for 1.x compatibility). */
  maxThreadsPerGroup: number;
  maxThreadsPerThreadgroup: { width: number; height: number; depth: number };
  maxThreadgroupMemoryLength: number;
  maxBufferLength: number;
  recommendedMaxWorkingSetSize: number;
  hasUnifiedMemory: boolean;
  /** Supported Apple GPU families, e.g. `["apple4", ..., "apple9"]` (`apple10`/`apple11` on newer GPUs). */
  gpuFamilies: string[];
};

/**
 * What the device and OS support beyond the classic Metal API, from `getMetalCapabilities()`.
 * Every probe is guarded, so unsupported features are `false` rather than errors.
 */
export type MetalCapabilities = {
  /** The running OS version, e.g. `"26.4"`. */
  osVersion: string;
  /**
   * True when the module was compiled with the iOS 26+ device SDK, so the Metal 4 probes exist in
   * the binary. Always false in the Simulator, whose SDK has no Metal 4 symbols.
   */
  compiledWithMetal4SDK: boolean;
  /** Highest supported `MTLGPUFamily.appleN` generation (e.g. `9` for A17 Pro / M3), or null. */
  appleGPUFamily: number | null;
  /** `supportsFamily(.metal3)`. */
  metal3: boolean;
  /** `supportsFamily(.metal4)` (iOS 26+, Apple A14 / M1 or newer). */
  metal4: boolean;
  /** An `MTL4CommandQueue` could be created. */
  mtl4CommandQueue: boolean;
  /** An `MTL4Compiler` could be created. */
  mtl4Compiler: boolean;
  /** A small `MTLTensor` (Metal 4 machine-learning resource) could be allocated. */
  tensors: boolean;
  /** An `MTLResidencySet` could be created (iOS 18+). */
  residencySets: boolean;
  /** `supportsRaytracing`. */
  raytracing: boolean;
  /** MetalFX spatial upscaling (used by the view's `renderScale`). */
  metalFXSpatial: boolean;
  /** MetalFX temporal upscaling is supported by the device. */
  metalFXTemporal: boolean;
  /** MetalFX frame interpolation (iOS 26+) is supported by the device. */
  metalFXFrameInterpolation: boolean;
  /** Object/mesh shader stages (Apple7 / A14 and newer). */
  meshShaders: boolean;
  /** `dispatchThreads` with non-uniform threadgroups (Apple4 / A11 and newer). */
  nonUniformThreadgroups: boolean;
  /** MetalFX combined denoising and upscaling (iOS 26, newer GPUs). */
  metalFXDenoisedScaling: boolean;
  /** Tier 2 argument buffers, needed by `createArgumentBuffer` (A13 and newer). */
  argumentBuffers: boolean;
  /** GPU timestamps between passes, needed by `submitPasses(..., { profile: true })`. */
  gpuTimestamps: boolean;
  /** Metal Performance Shaders: image filters, matrices and Fourier transforms. */
  performanceShaders: boolean;
  /** BC1-BC7 compressed textures. */
  bcTextureCompression: boolean;
  /** Why `metal4` is false, when it is. */
  unsupportedReason?: string;
};

// Texture Types

export type TextureUsage =
  "ShaderRead" | "ShaderWrite" | "RenderTarget" | "PixelFormatView";

export type TextureDescriptor = {
  width: number;
  /** 1 for `1D` and `TextureBuffer` textures. */
  height: number;
  pixelFormat: MTLPixelFormat;
  /** One usage or a list of usages. Defaults to `ShaderRead`. */
  usage?: TextureUsage | TextureUsage[];
  mipmapLevelCount?: number;
  sampleCount?: number;
  arrayLength?: number;
  depth?: number;
  /**
   * Defaults to `Shared` (CPU-visible; Apple GPUs have unified memory). `Private` textures are
   * uploaded/read through a blit. Depth and multisample textures are always `Private`.
   * `Managed` is macOS-only and rejected on iOS.
   */
  storageMode?: "Shared" | "Private" | "Managed";
  /** Defaults to 2D, 2DArray, 2DMultisample or 3D, depending on the other fields. */
  textureType?: TextureType;
  /** Allocate from this heap. The storage mode is the heap's. */
  heapId?: string;
  /** Use a buffer's memory instead of allocating: a linear 2D texture, or a `TextureBuffer`. */
  bufferId?: string;
  bufferOffset?: number;
  /** Row pitch in the buffer. Defaults to the smallest aligned pitch. */
  bytesPerRow?: number;
  label?: string;
};

export type Texture = {
  id: string;
  width: number;
  height: number;
  pixelFormat: MTLPixelFormat;
  mipmapLevelCount: number;
  sampleCount: number;
  arrayLength: number;
  depth: number;
  storageMode: "Shared" | "Private";
  textureType: TextureType;
};

export type TextureLoadOptions = {
  /** Decode as sRGB. Defaults to false so texel values match the file bytes. */
  srgb?: boolean;
  storageMode?: "Shared" | "Private";
  generateMipmaps?: boolean;
  /** Defaults to `ShaderRead`. */
  usage?: TextureUsage | TextureUsage[];
  /** Flip the image so that its first row is at the top or at the bottom. */
  origin?: "TopLeft" | "BottomLeft" | "FlippedVertically";
  /** `Vertical`: the image is six square faces on top of each other; load it as a cube map. */
  cubeLayout?: "Vertical";
};

/** A region. The sizes default to the rest of the mip level; `z`/`depth` are for 3D textures. */
export type TextureRegion = {
  x?: number;
  y?: number;
  z?: number;
  width?: number;
  height?: number;
  depth?: number;
};

export type TextureTransferOptions = {
  /** Row pitch of the data. Defaults to tightly packed (`width * bytesPerPixel`). */
  bytesPerRow?: number;
  mipmapLevel?: number;
  /** Array slice or cube face. */
  slice?: number;
};

// Buffer Types
export type BufferDescriptor = {
  length: number;
  /**
   * Defaults to `StorageModeShared`. `StorageModePrivate` buffers are read and written through a
   * blit. `StorageModeManaged` is macOS-only and rejected on iOS.
   */
  options?:
    | "CPUCacheModeDefaultCache"
    | "CPUCacheModeWriteCombined"
    | "StorageModeShared"
    | "StorageModeManaged"
    | "StorageModePrivate";
  /** Allocate from this heap. The storage mode is the heap's. */
  heapId?: string;
  label?: string;
};

export type Buffer = {
  id: string;
  length: number;
  storageMode: "Shared" | "Private";
};

// Compute

export type ThreadSize = {
  width: number;
  height?: number;
  depth?: number;
};

export type ComputePipelineState = {
  id: string;
  functionName: string;
  threadExecutionWidth: number;
  maxTotalThreadsPerThreadgroup: number;
};

export type DispatchComputeOptions = {
  /** Defaults to `{ width: threadExecutionWidth }`. */
  threadsPerThreadgroup?: ThreadSize;
  /** Texture ids bound at `[[texture(0)]]`, `[[texture(1)]]`, ... */
  textures?: string[];
};

/**
 * One step of `dispatchComputeBatch`. Give exactly one of `threadgroups` (whole threadgroups, like
 * `dispatchCompute`), `threads` (an exact grid of threads; edge threadgroups are trimmed),
 * `indirectBufferId` or `indirectCommandBufferId`.
 */
export type ComputeStep = ComputePassStep & {
  /**
   * Defaults to the pipeline's `threadExecutionWidth` for `threadgroups`, and to a shape that fills
   * `maxTotalThreadsPerThreadgroup` for `threads`.
   */
  threadsPerThreadgroup?: ThreadSize;
  /** Encode this step this many times in a row (e.g. simulation iterations). Defaults to 1. */
  repeatCount?: number;
};

export type ComputeBatchResult = {
  /** GPU time of the whole command buffer, or null if unavailable. */
  gpuTimeMs: number | null;
  /** Time from commit to completion. */
  cpuTimeMs: number;
  /** Dispatches encoded (sum of every step's `repeatCount`). */
  dispatchCount: number;
};

export type ComputeDispatchResult = {
  /** GPU execution time from the command buffer's `gpuStartTime`/`gpuEndTime`. */
  gpuTimeMs: number | null;
  /** Wall-clock time from commit to completion. */
  cpuTimeMs: number;
  threadgroups: { width: number; height: number; depth: number };
  threadsPerThreadgroup: { width: number; height: number; depth: number };
};

// Shader Types
export type ShaderDescriptor = {
  /** Id returned by `createShaderLibrary`. Required. */
  libraryId: string;
  /** Required unless `meshFunction` is set. */
  vertexFunction?: string;
  fragmentFunction?: string;
  /** Mesh pipelines (A14 / M1 and newer): optional object stage. */
  objectFunction?: string;
  /** Builds a mesh pipeline instead of a vertex pipeline; draw it with `meshThreadgroups`. */
  meshFunction?: string;
  /** Mesh pipelines: size of the object stage's payload, when the shader does not declare it. */
  payloadMemoryLength?: number;
  /** Values for the functions' `[[function_constant(n)]]` declarations, by name. */
  constants?: FunctionConstants;
  label?: string;
  /** Look the pipeline up in this archive, and add it when it is missing. */
  binaryArchiveId?: string;
  /** Needed to use the pipeline in `createIndirectCommandBuffer`. */
  supportIndirectCommandBuffers?: boolean;
  maxVertexAmplificationCount?: number;
  /** @deprecated Ignored. Use `createComputePipelineState(libraryId, functionName)`. */
  computeFunction?: string;
  /** Layout of `[[stage_in]]` vertex data. Not needed by `[[vertex_id]]`-driven shaders. */
  vertexDescriptor?: VertexDescriptor;
  colorAttachments?: Partial<ColorAttachmentDescriptor>[];
  depthAttachmentPixelFormat?: MTLPixelFormat;
  stencilAttachmentPixelFormat?: MTLPixelFormat;
  sampleCount?: number;
  /** @deprecated Ignored; `sampleCount` sets the raster sample count. */
  rasterSampleCount?: number;
  alphaToCoverageEnabled?: boolean;
  alphaToOneEnabled?: boolean;
  rasterizationEnabled?: boolean;
  /** Needed when the vertex function writes `[[render_target_array_index]]`. */
  inputPrimitiveTopology?: "Unspecified" | "Point" | "Line" | "Triangle";
  /** @deprecated Ignored: use mesh shaders instead of tessellation. */
  tessellationPartitionMode?:
    "Pow2" | "Integer" | "FractionalOdd" | "FractionalEven";
  /** @deprecated Ignored: use mesh shaders instead of tessellation. */
  maxTessellationFactor?: number;
  /** @deprecated Ignored: use mesh shaders instead of tessellation. */
  tessellationFactorScaleEnabled?: boolean;
  /** @deprecated Ignored: use mesh shaders instead of tessellation. */
  tessellationFactorFormat?: "Half" | "Float";
  /** @deprecated Ignored: use mesh shaders instead of tessellation. */
  tessellationControlPointIndexType?: "None" | "UInt16" | "UInt32";
  /** @deprecated Ignored: use mesh shaders instead of tessellation. */
  tessellationFactorStepFunction?:
    | "Constant"
    | "PerPatch"
    | "PerPatchAndPerInstance"
    | "PerInstance"
    | "PerPatchAndPerInstance";
  /** @deprecated Ignored: use mesh shaders instead of tessellation. */
  tessellationOutputWindingOrder?: MTLWinding;
};

export type VertexDescriptor = {
  layouts: VertexBufferLayoutDescriptor[];
  attributes: VertexAttributeDescriptor[];
};

export type VertexBufferLayoutDescriptor = {
  /** A multiple of 4. */
  stride: number;
  /** Defaults to `PerVertex`. */
  stepFunction?: "Constant" | "PerVertex" | "PerInstance";
  /** Defaults to 1. */
  stepRate?: number;
};

export type VertexAttributeDescriptor = {
  format:
    | "UChar"
    | "Char"
    | "UCharNormalized"
    | "CharNormalized"
    | "UChar4Normalized_BGRA"
    | "UShort"
    | "Short"
    | "UShortNormalized"
    | "ShortNormalized"
    | "Half"
    | "UChar2"
    | "UChar3"
    | "UChar4"
    | "Char2"
    | "Char3"
    | "Char4"
    | "UChar2Normalized"
    | "UChar3Normalized"
    | "UChar4Normalized"
    | "Char2Normalized"
    | "Char3Normalized"
    | "Char4Normalized"
    | "UShort2"
    | "UShort3"
    | "UShort4"
    | "Short2"
    | "Short3"
    | "Short4"
    | "UShort2Normalized"
    | "UShort3Normalized"
    | "UShort4Normalized"
    | "Short2Normalized"
    | "Short3Normalized"
    | "Short4Normalized"
    | "Half2"
    | "Half3"
    | "Half4"
    | "Float"
    | "Float2"
    | "Float3"
    | "Float4"
    | "Int"
    | "Int2"
    | "Int3"
    | "Int4"
    | "UInt"
    | "UInt2"
    | "UInt3"
    | "UInt4"
    | "Int1010102Normalized"
    | "UInt1010102Normalized";
  /** Defaults to 0. */
  offset?: number;
  /** Index into `layouts`, and the `[[buffer(i)]]` the data is bound at. Defaults to 0. */
  bufferIndex?: number;
};

export type ColorAttachmentDescriptor = {
  pixelFormat: MTLPixelFormat;
  isBlendingEnabled: boolean;
  rgbBlendOperation: MTLBlendOperation;
  alphaBlendOperation: MTLBlendOperation;
  sourceRGBBlendFactor: MTLBlendFactor;
  sourceAlphaBlendFactor: MTLBlendFactor;
  destinationRGBBlendFactor: MTLBlendFactor;
  destinationAlphaBlendFactor: MTLBlendFactor;
  /** Channels to write. Defaults to `All`. */
  writeMask?: ColorWriteMask | ColorWriteMask[];
};

export type ColorWriteMask =
  "None" | "Red" | "Green" | "Blue" | "Alpha" | "All";

// Render Pipeline Types
export type RenderPipelineState = {
  id: string;
  vertexFunction: string;
  fragmentFunction: string;
  colorAttachments: {
    pixelFormat: MTLPixelFormat;
    isBlendingEnabled: boolean;
  }[];
  sampleCount: number;
  rasterSampleCount: number;
  alphaToCoverageEnabled: boolean;
  alphaToOneEnabled: boolean;
  rasterizationEnabled: boolean;
};

/** @deprecated Not used. Passes are described by `RenderPass`. */
export type RenderPassDescriptor = {
  colorAttachments: ColorAttachmentDescriptor[];
  depthAttachment?: DepthStencilAttachmentDescriptor;
  stencilAttachment?: DepthStencilAttachmentDescriptor;
  visibilityResultBuffer?: Buffer;
  renderTargetArrayLength: number;
  renderTargetWidth: number;
  renderTargetHeight: number;
  defaultRasterSampleCount: number;
  rasterSampleCount: number;
  imageblockSampleLength: number;
  threadgroupMemoryLength: number;
  tileWidth: number;
  tileHeight: number;
};

/** @deprecated Not used. See `DepthAttachment` and `StencilAttachment`. */
export type DepthStencilAttachmentDescriptor = {
  texture: Texture;
  level: number;
  slice: number;
  depthPlane: number;
  loadAction: "DontCare" | "Load" | "Clear";
  storeAction:
    | "DontCare"
    | "Store"
    | "MultisampleResolve"
    | "StoreAndMultisampleResolve"
    | "Unknown"
    | "CustomSampleDepthStore";
  clearDepth: number;
  clearStencil: number;
};

// Screenshots and performance

export type ScreenshotOptions = {
  /** `base64` (default) returns a base64 PNG; `file` writes a PNG to the caches directory. */
  result?: "base64" | "file";
};

export type Screenshot = {
  width: number;
  height: number;
  /** Base64-encoded PNG (when `result` is `base64`). */
  base64?: string;
  /** `file://` URI of the PNG (when `result` is `file`). */
  uri?: string;
};

export type PerformanceInfo = {
  /** Average CPU frame interval of the view over the last 60 frames, in ms (0 before any frame). */
  frameTime: number;
  fps: number;
  /** GPU time of the most recent view frame, in ms. */
  gpuFrameTime: number | null;
  /** GPU time of the most recent `dispatchCompute`, in ms. */
  lastComputeGpuTime: number | null;
  framesRendered: number;
  /** Draw calls in the most recent view frame. */
  drawCallCount: number;
  /** Triangles in the most recent view frame. */
  triangleCount: number;
  deviceName?: string;
  recommendedMaxWorkingSetSize?: number;
  currentAllocatedSize?: number;
  resourceCounts: {
    textures: number;
    buffers: number;
    shaderLibraries: number;
    computePipelines: number;
    renderPipelines: number;
  };
};

// Mesh Types

export type MeshDescriptor = {
  /** Bound from `[[buffer(0)]]` on. Buffers from `createBuffer...` (only the `id` is used). */
  vertexBuffers: Pick<Buffer, "id">[];
  vertexCount: number;
  primitiveType: MTLPrimitiveType;
  indexBuffer?: Pick<Buffer, "id">;
  /** Defaults to the whole index buffer. */
  indexCount?: number;
  /** Defaults to `UInt32`. */
  indexType?: MTLIndexType;
};

/**
 * Geometry to draw with a draw call's `meshId` or in a scene. Loaded meshes have one interleaved
 * vertex buffer (`MESH_VERTEX_MSL`: position, normal, uv; 32 bytes) and one index buffer.
 */
export type Mesh = {
  id: string;
  vertexBuffers: Buffer[];
  vertexCount: number;
  primitiveType: MTLPrimitiveType;
  indexBuffer?: Buffer;
  /** Indices of all submeshes together. */
  indexCount?: number;
  indexType?: MTLIndexType;
  submeshes: Submesh[];
  /** Loaded meshes only. */
  boundingBox?: { min: number[]; max: number[] };
};

/** A range of a mesh with one material. */
export type Submesh = {
  indexBuffer?: Buffer;
  indexCount: number;
  indexType: MTLIndexType;
  primitiveType: MTLPrimitiveType;
  geometryType: "TypePoint" | "TypeLine" | "TypeTriangle" | "TypeTriangleStrip";
  /** Index into a scene's `materials`, in the order the materials appear in the file. */
  materialIndex: number;
};

// Animation Types

export type AnimationDescriptor = {
  /** Seconds. */
  duration: number;
  /** Times to play. Defaults to 1; `Infinity` repeats until stopped. */
  repeatCount?: number;
  /** Play backwards after each forward run (which doubles the length of a repeat). */
  autoreverses?: boolean;
  /** Defaults to `Linear`. */
  timingFunction?:
    "Linear" | "EaseIn" | "EaseOut" | "EaseInEaseOut" | "Default";
  /**
   * Floats the animation writes into a Shared buffer, natively and for every frame. Point it at a
   * view's `uniformBufferId` to animate a shader without running JavaScript.
   */
  target?: AnimationTarget;
};

export type AnimationTarget = {
  bufferId: string;
  /** Byte offset of the first Float32. */
  offset?: number;
  from: number[];
  /** As many values as `from`. */
  to: number[];
};

export type Animation = {
  id: string;
  duration: number;
  /** -1 when the animation repeats until stopped. */
  repeatCount: number;
  autoreverses: boolean;
  timingFunction: string;
  isRunning: boolean;
  /** Seconds, counted over all repeats. */
  currentTime: number;
  /** Eased position between `from` (0) and `to` (1). */
  progress: number;
};

// Event Types

export type OnLoadEventPayload = {
  /** Name of the Metal device, emitted after the first frame is encoded. */
  deviceName: string;
};

/** Emitted at most once per second while the view renders. */
export type OnRenderEventPayload = Pick<
  PerformanceInfo,
  | "frameTime"
  | "fps"
  | "gpuFrameTime"
  | "lastComputeGpuTime"
  | "framesRendered"
  | "drawCallCount"
  | "triangleCount"
>;

export type OnErrorEventPayload = {
  error: string;
  code: string;
};

/** Sent when an animation ends (`completed: true`) or is stopped while running. */
export type OnAnimationCompleteEventPayload = {
  animationId: string;
  completed: boolean;
};

/** The module emits no events; view events are delivered through `MunimMetalkitView` props. */
export type MunimMetalkitModuleEvents = Record<never, never>;

/** Imperative methods available on a `MunimMetalkitView` ref (iOS). */
export type MunimMetalkitViewRef = {
  /** Renders a frame and returns its pixels as a PNG. */
  takeScreenshot(options?: ScreenshotOptions): Promise<Screenshot>;
  /** Renders one frame now (works while `paused`). */
  renderFrame(): Promise<void>;
};

// View Props
export type MunimMetalkitViewProps = {
  ref?: Ref<MunimMetalkitViewRef>;
  style?: StyleProp<ViewStyle>;

  // Rendering props (applied to the underlying MTKView)
  /**
   * Display-link rate. Defaults to 60; `0` means the screen's maximum (120 on ProMotion displays;
   * iPhones also need `CADisableMinimumFrameDurationOnPhone` in Info.plist for more than 60).
   */
  preferredFramesPerSecond?: number;
  /** When true the view only redraws on demand (MTKView semantics). Defaults to false. */
  enableSetNeedsDisplay?: boolean;
  /** Pauses the render loop. Defaults to false. */
  paused?: boolean;
  autoResizeDrawable?: boolean;
  /** Fixed drawable size in pixels. Disables auto-resizing while set. */
  drawableSize?: { width: number; height: number };
  colorPixelFormat?: MTLPixelFormat;
  depthStencilPixelFormat?: MTLPixelFormat;
  sampleCount?: number;
  clearColor?: { red: number; green: number; blue: number; alpha: number };

  // Custom rendering (iOS). Everything below runs natively on every display-link frame; JavaScript
  // is not called per frame. Resources are retained by the view while bound.

  /**
   * A pipeline from `createRenderPipelineState` to draw with instead of the built-in shader. Its
   * color attachment must match `colorPixelFormat` and its `sampleCount` the view's; its depth
   * format must be unset or equal to `depthStencilPixelFormat` (with depth, the view tests
   * `less` and writes depth).
   */
  renderPipelineId?: string;
  /** Vertices per draw (`drawPrimitives`). Defaults to 3 (one fullscreen triangle). */
  vertexCount?: number;
  /** Instances per draw. Defaults to 1. */
  instanceCount?: number;
  /** Defaults to `"Triangle"`. */
  primitiveType?: MTLPrimitiveType;
  /** Draw indexed: this buffer's indices instead of `vertexCount` vertices. */
  indexBufferId?: string;
  /** Defaults to `UInt32`. */
  indexType?: MTLIndexType;
  /** Defaults to the whole index buffer. */
  indexCount?: number;
  /** Defaults to `None`. */
  cullMode?: MTLCullMode;
  /** Defaults to `Clockwise`. */
  frontFacingWinding?: MTLWinding;
  /**
   * A compute pipeline dispatched every frame before the render pass, with the same bindings as
   * the render pipeline (e.g. simulate particles, or write a texture the fragment shader samples).
   */
  computePipelineId?: string;
  /** Threads of the per-frame compute dispatch. Defaults to one thread per render-target pixel. */
  computeThreads?: ThreadSize;
  /** Buffer ids bound at `[[buffer(i)]]` in the vertex, fragment and compute stages (at most 29). */
  buffers?: string[];
  /** Texture ids bound at `[[texture(i)]]` in the vertex, fragment and compute stages. */
  textures?: string[];
  /** Sampler ids bound at `[[sampler(i)]]` in the vertex, fragment and compute stages. */
  samplers?: string[];
  /**
   * A Shared buffer whose contents are snapshotted every frame and bound at
   * `[[buffer(UNIFORMS_INDEX)]]` (29). Write it from JavaScript with `mapBuffer` (no native call)
   * or `updateBuffer`; frames already in flight keep their own copy (triple-buffered).
   */
  uniformBufferId?: string;
  /**
   * Render at this fraction of the drawable size (0 < scale <= 1) and upscale to full size with
   * MetalFX spatial upscaling. Reports `ERR_UNSUPPORTED` through `onError` and renders at full size
   * where MetalFX is unavailable (Simulator, older GPUs) or with `sampleCount` > 1. Defaults to 1.
   */
  renderScale?: number;

  // Event handlers
  onLoad?: (event: { nativeEvent: OnLoadEventPayload }) => void;
  onRender?: (event: { nativeEvent: OnRenderEventPayload }) => void;
  onError?: (event: { nativeEvent: OnErrorEventPayload }) => void;
  /** An animation ended or was stopped. Every mounted view is told about every animation. */
  onAnimationComplete?: (event: {
    nativeEvent: OnAnimationCompleteEventPayload;
  }) => void;

  // Scene rendering (iOS)

  /**
   * Meshes and materials to draw with the built-in Blinn-Phong renderer when there is no
   * `renderPipelineId`.
   */
  scene?: SceneDescriptor;
  /** Defaults to 5 units in front of the origin, looking at it. */
  camera?: CameraDescriptor;
  /** Defaults to the scene's ambient and directional light. */
  lighting?: LightingDescriptor;
};

// Scene Types

type Vector3 = { x: number; y: number; z: number };

export type SceneMesh = Pick<Mesh, "id"> & {
  /** Object-to-world matrix: 16 numbers, column-major. */
  transform?: number[];
  /** Use this material for every submesh. */
  materialIndex?: number;
};

export type SceneDescriptor = {
  /**
   * Meshes whose first vertex buffer is laid out like `MESH_VERTEX_MSL` (every loaded mesh is).
   * The objects from `loadMesh...` can be passed as they are.
   */
  meshes: SceneMesh[];
  /** Not needed: materials refer to their textures. */
  textures?: Pick<Texture, "id">[];
  materials?: MaterialDescriptor[];
  /** Animations to start with the scene. */
  animations?: Pick<Animation, "id">[];
  /** Used when no `lighting` is set. */
  ambientLightColor?: RGBA;
  directionalLightColor?: RGBA;
  directionalLightDirection?: Vector3;
};

/** A right-handed perspective camera. */
export type CameraDescriptor = {
  position: Vector3;
  /** Point to look at. Defaults to the origin. */
  target?: Vector3;
  /** Defaults to +y. */
  up?: Vector3;
  /** Vertical field of view in degrees. Defaults to 60. */
  fov?: number;
  /** Defaults to 0.1. */
  near?: number;
  /** Defaults to 1000. */
  far?: number;
  /** Defaults to the drawable's. */
  aspectRatio?: number;
};

/** At most 16 point and spot lights together. */
export type LightingDescriptor = {
  ambientColor?: RGBA;
  directionalColor?: RGBA;
  /** The direction the light travels in. */
  directionalDirection?: Vector3;
  pointLights?: PointLightDescriptor[];
  spotLights?: SpotLightDescriptor[];
};

/** `1 / (constant + linear * d + quadratic * d * d)`. Defaults to no falloff. */
export type LightAttenuation = {
  constant?: number;
  linear?: number;
  quadratic?: number;
};

export type PointLightDescriptor = {
  position: Vector3;
  color?: RGBA;
  /** Defaults to 1. */
  intensity?: number;
  attenuation?: LightAttenuation;
};

export type SpotLightDescriptor = {
  position: Vector3;
  direction: Vector3;
  color?: RGBA;
  /** Defaults to 1. */
  intensity?: number;
  /** Degrees from the axis at which the light starts to fade. Defaults to 20. */
  innerConeAngle?: number;
  /** Degrees from the axis at which it is dark. Defaults to 30. */
  outerConeAngle?: number;
  attenuation?: LightAttenuation;
};

export type MaterialDescriptor = {
  /** Your own name for the material; not used by the renderer. */
  id?: string;
  /** An alpha below 1 blends with what was drawn before (sort such meshes yourself). */
  diffuseColor?: RGBA;
  specularColor?: RGBA;
  /** Blinn-Phong exponent. Defaults to 32. */
  shininess?: number;
  diffuseTexture?: Pick<Texture, "id">;
  /** Tangent-space normals. */
  normalTexture?: Pick<Texture, "id">;
  specularTexture?: Pick<Texture, "id">;
  emissiveTexture?: Pick<Texture, "id">;
  /** Red channel: how much the highlight takes the diffuse color. */
  metallicTexture?: Pick<Texture, "id">;
  /** Red channel: dims and widens the highlight. */
  roughnessTexture?: Pick<Texture, "id">;
  /** Red channel: darkens the ambient light. */
  occlusionTexture?: Pick<Texture, "id">;
};

export type SceneRenderDescriptor = {
  /** 2D color texture with the `RenderTarget` usage. */
  textureId: string;
  scene: SceneDescriptor;
  camera?: CameraDescriptor;
  lighting?: LightingDescriptor;
  /** Defaults to opaque black. */
  clearColor?: RGBA;
};

// 2D canvas types. Coordinates are pixels from the top-left corner.

export type Point2D = {
  x: number;
  y: number;
};

/** Components from 0 to 1, not premultiplied. */
export type Color2D = {
  red: number;
  green: number;
  blue: number;
  alpha: number;
};

export type BlendMode2D =
  | "normal"
  | "multiply"
  | "screen"
  | "overlay"
  | "softLight"
  | "hardLight"
  | "colorDodge"
  | "colorBurn"
  | "darken"
  | "lighten"
  | "difference"
  | "exclusion";

/** A blend mode, or one of the HTML canvas `globalCompositeOperation` names. */
export type CompositeOperation2D =
  | BlendMode2D
  | "source-over"
  | "source-in"
  | "source-out"
  | "source-atop"
  | "destination-over"
  | "destination-in"
  | "destination-out"
  | "destination-atop"
  | "copy"
  | "xor"
  | "lighter";

export type BrushStyle = {
  color: Color2D;
  /** Stroke width; strokes have round caps and joins. */
  size: number;
  /** Defaults to 1. */
  opacity?: number;
  blendMode?: BlendMode2D;
};

export type LineStyle = {
  color: Color2D;
  width: number;
  capStyle?: "butt" | "round" | "square";
  joinStyle?: "miter" | "round" | "bevel";
  dashPattern?: number[];
};

export type FillStyle = {
  color: Color2D;
  pattern?: "solid" | "horizontal" | "vertical" | "diagonal" | "crosshatch";
};

export type TextStyle = {
  /** An installed font family, or `"System"` (the default). */
  fontFamily?: string;
  /** Pixels. Defaults to 16. */
  fontSize?: number;
  fontWeight?:
    | "normal"
    | "bold"
    | "100"
    | "200"
    | "300"
    | "400"
    | "500"
    | "600"
    | "700"
    | "800"
    | "900";
  fontStyle?: "normal" | "italic" | "oblique";
  /** Defaults to black. */
  color?: Color2D;
  alignment?: "left" | "center" | "right";
  baseline?: "top" | "middle" | "bottom" | "alphabetic" | "hanging";
};

export type Rectangle2D = {
  x: number;
  y: number;
  width: number;
  height: number;
};

export type Circle2D = {
  center: Point2D;
  radius: number;
};

export type Ellipse2D = {
  center: Point2D;
  radiusX: number;
  radiusY: number;
};

export type Path2D = {
  points: Point2D[];
  closed?: boolean;
};

export type Canvas2D = {
  id: string;
  width: number;
  height: number;
  pixelFormat: MTLPixelFormat;
  /**
   * The canvas itself, not a copy: drawing is visible to shaders without an upload. Colors are
   * premultiplied. The texture keeps its id when the canvas is resized.
   */
  texture: Texture;
};

/** @deprecated Not used: layers store pixels, not commands. */
export type DrawingCommand = {
  id: string;
  type: "line" | "rectangle" | "circle" | "ellipse" | "path" | "text" | "image";
  data: unknown;
  style: BrushStyle | LineStyle | FillStyle | TextStyle;
  timestamp: number;
};

export type DrawingLayer = {
  id: string;
  name: string;
  visible: boolean;
  opacity: number;
  blendMode: string;
  /** @deprecated Always empty: layers store pixels, not commands. */
  commands: DrawingCommand[];
};

/** @deprecated Not used by any method. */
export type DrawingCanvas = {
  id: string;
  width: number;
  height: number;
  layers: DrawingLayer[];
  activeLayerId: string;
  backgroundColor: Color2D;
};
