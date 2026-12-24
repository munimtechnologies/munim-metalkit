import type { HybridObject } from "react-native-nitro-modules";

/*
 * Native (Nitro) spec of the munim-metalkit module.
 *
 * These are wire types, not the public API: the public types live in `MunimMetalkit.types.ts`
 * and `MunimMetalkitModule.ts` adapts between the two (typed arrays -> ArrayBuffer, `undefined`
 * -> `null`, `{ nativeEvent }` wrappers, error codes). Enum-like values (pixel formats, storage
 * modes, ...) are plain strings here so that unknown values reach native code and are rejected
 * with `ERR_INVALID_ARGUMENT`, as before, instead of failing JSI conversion.
 *
 * Flat, hot calls have typed methods. Everything that takes a nested descriptor goes through
 * `invoke`, whose JSON native code decodes into typed records with the same error codes.
 *
 * Every input field is optional because native code applies the documented defaults.
 * Rejections carry their error code as a `[ERR_...]` message prefix, which the TypeScript
 * wrapper turns into `error.code`.
 */

export interface NativeSize {
  width: number;
  height: number;
  depth: number;
}

export interface NativeThreadSize {
  width?: number;
  height?: number;
  depth?: number;
}

export interface NativeDeviceInfo {
  name: string;
  maxThreadsPerThreadgroup: NativeSize;
  maxThreadgroupMemoryLength: number;
  maxBufferLength: number;
  recommendedMaxWorkingSetSize: number;
  hasUnifiedMemory: boolean;
  gpuFamilies: string[];
}

export interface NativeMetalCapabilities {
  osVersion: string;
  compiledWithMetal4SDK: boolean;
  appleGPUFamily?: number;
  metal3: boolean;
  metal4: boolean;
  mtl4CommandQueue: boolean;
  mtl4Compiler: boolean;
  tensors: boolean;
  residencySets: boolean;
  raytracing: boolean;
  metalFXSpatial: boolean;
  metalFXTemporal: boolean;
  metalFXFrameInterpolation: boolean;
  meshShaders: boolean;
  nonUniformThreadgroups: boolean;
  metalFXDenoisedScaling: boolean;
  argumentBuffers: boolean;
  gpuTimestamps: boolean;
  performanceShaders: boolean;
  bcTextureCompression: boolean;
  unsupportedReason?: string;
}

export interface NativeTextureRegion {
  x?: number;
  y?: number;
  z?: number;
  width?: number;
  height?: number;
  depth?: number;
}

export interface NativeTextureTransferOptions {
  bytesPerRow?: number;
  mipmapLevel?: number;
  slice?: number;
}

export interface NativeBuffer {
  id: string;
  length: number;
  storageMode: string;
}

export interface NativeDispatchOptions {
  threadsPerThreadgroup?: NativeThreadSize;
  textures?: string[];
}

export interface NativeComputeDispatchResult {
  gpuTimeMs?: number;
  cpuTimeMs: number;
  threadgroups: NativeSize;
  threadsPerThreadgroup: NativeSize;
}

export interface NativeScreenshotOptions {
  result?: string;
}

export interface NativeScreenshot {
  width: number;
  height: number;
  base64?: string;
  uri?: string;
}

export interface NativeResourceCounts {
  textures: number;
  buffers: number;
  shaderLibraries: number;
  computePipelines: number;
  renderPipelines: number;
}

/** View frame statistics (also the `onRender` payload). */
export interface NativeFrameStats {
  frameTime: number;
  fps: number;
  gpuFrameTime?: number;
  lastComputeGpuTime?: number;
  framesRendered: number;
  drawCallCount: number;
  triangleCount: number;
}

export interface NativePerformanceInfo {
  stats: NativeFrameStats;
  deviceName?: string;
  recommendedMaxWorkingSetSize?: number;
  currentAllocatedSize?: number;
  resourceCounts: NativeResourceCounts;
}

export interface MunimMetalkit extends HybridObject<{
  ios: "swift";
  android: "kotlin";
}> {
  // Device
  isMetalAvailable(): boolean;
  getDeviceInfo(): Promise<NativeDeviceInfo>;
  getMetalCapabilities(): Promise<NativeMetalCapabilities>;

  // Descriptor-driven API: render passes, ray tracing, tensors, the 2D canvas, ... `args` is the
  // JSON array of arguments of the public method `name`; binary arguments travel in `data` and
  // are referenced from the JSON as `{ "$data": [byteOffset, byteLength] }`. See `src/invoke.ts`.
  // (Not called `method`: nitrogen's generated Android code uses that name for a local variable.)
  /** Resolves with the JSON of the result. */
  invoke(name: string, args: string, data?: ArrayBuffer): Promise<string>;
  /** Same, for methods that return raw bytes. */
  invokeBytes(
    name: string,
    args: string,
    data?: ArrayBuffer,
  ): Promise<ArrayBuffer>;

  // Textures
  updateTexture(
    textureId: string,
    data: ArrayBuffer,
    region?: NativeTextureRegion,
    options?: NativeTextureTransferOptions,
  ): Promise<void>;
  readTexture(
    textureId: string,
    region?: NativeTextureRegion,
    options?: NativeTextureTransferOptions,
  ): Promise<ArrayBuffer>;
  generateMipmaps(textureId: string): Promise<void>;
  releaseTexture(textureId: string): Promise<void>;

  // Buffers
  createBufferWithData(
    data: ArrayBuffer,
    options?: string,
  ): Promise<NativeBuffer>;
  updateBuffer(
    bufferId: string,
    data: ArrayBuffer,
    offset?: number,
  ): Promise<void>;
  getBufferContents(bufferId: string): Promise<ArrayBuffer>;
  /** Zero-copy view of a Shared buffer's memory (keeps the buffer alive until collected). */
  mapBuffer(bufferId: string): ArrayBuffer;
  releaseBuffer(bufferId: string): Promise<void>;

  // Shaders and pipelines
  getShaderLibraryFunctionNames(libraryId: string): Promise<string[]>;
  releaseShaderLibrary(libraryId: string): Promise<void>;
  releaseComputePipelineState(pipelineId: string): Promise<void>;
  dispatchCompute(
    pipelineId: string,
    buffers: string[],
    threadgroups: NativeThreadSize,
    options?: NativeDispatchOptions,
  ): Promise<NativeComputeDispatchResult>;
  releaseRenderPipelineState(pipelineId: string): Promise<void>;

  // View control (applies to every mounted MunimMetalkitView)
  startRendering(): Promise<void>;
  stopRendering(): Promise<void>;
  pauseRendering(): Promise<void>;
  resumeRendering(): Promise<void>;
  setNeedsDisplay(): Promise<void>;
  setPreferredFramesPerSecond(fps: number): Promise<void>;
  setClearColor(
    red: number,
    green: number,
    blue: number,
    alpha: number,
  ): Promise<void>;
  setDrawableSize(width: number, height: number): Promise<void>;

  // Utilities
  takeScreenshot(options?: NativeScreenshotOptions): Promise<NativeScreenshot>;
  getPerformanceInfo(): Promise<NativePerformanceInfo>;
}
