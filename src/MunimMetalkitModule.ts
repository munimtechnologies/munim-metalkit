import { NitroModules } from "react-native-nitro-modules";

import type * as T from "./MunimMetalkit.types";
import type * as G from "./gpu.types";
import { call, callSync, toArrayBuffer, toScreenshot } from "./internal";
import { invoke, invokeBytes } from "./invoke";
import { INVOKE_BYTES_METHOD_NAMES, INVOKE_METHOD_NAMES } from "./methodNames";
import type {
  MunimMetalkit as MunimMetalkitSpec,
  NativeBuffer,
  NativeComputeDispatchResult,
  NativeDeviceInfo,
  NativeMetalCapabilities,
  NativePerformanceInfo,
} from "./specs/MunimMetalkit.nitro";

/** A subscription returned by `addListener`. */
export type MunimMetalkitSubscription = { remove(): void };

/**
 * The native module, backed by a Nitro HybridObject. The module emits no events; the listener
 * methods (kept from the Expo `NativeModule` base class of 2.x) are no-ops.
 */
export declare class MunimMetalkitModule {
  PI: number;

  // Events: the module emits none (kept for compatibility with 2.x)

  addListener<EventName extends keyof T.MunimMetalkitModuleEvents>(
    eventName: EventName,
    listener: T.MunimMetalkitModuleEvents[EventName],
  ): MunimMetalkitSubscription;
  removeListener<EventName extends keyof T.MunimMetalkitModuleEvents>(
    eventName: EventName,
    listener: T.MunimMetalkitModuleEvents[EventName],
  ): void;
  removeAllListeners(eventName: keyof T.MunimMetalkitModuleEvents): void;
  emit<EventName extends keyof T.MunimMetalkitModuleEvents>(
    eventName: EventName,
    ...args: never[]
  ): void;
  listenerCount<EventName extends keyof T.MunimMetalkitModuleEvents>(
    eventName: EventName,
  ): number;

  // Device

  /** True on iOS devices/simulators with a Metal GPU. Always false on Android and web. */
  isMetalAvailable(): boolean;
  getDeviceInfo(): Promise<T.DeviceInfo>;
  /**
   * Reports Metal 4 support (MTL4 command queue and compiler, `MTLTensor`), residency sets and the
   * Apple GPU family. Never rejects on iOS for missing features; they are reported as `false`.
   */
  getMetalCapabilities(): Promise<T.MetalCapabilities>;

  // Textures

  createTexture(descriptor: T.TextureDescriptor): Promise<T.Texture>;
  /** Another view of a texture's memory: a mip level, slice, format or channel order. */
  createTextureView(descriptor: G.TextureViewDescriptor): Promise<T.Texture>;
  /** Loads an image from a `file://` or `http(s)://` URL. */
  loadTextureFromURL(
    url: string,
    options?: T.TextureLoadOptions,
  ): Promise<T.Texture>;
  /** Decodes encoded image bytes (PNG, JPEG, ...). */
  loadTextureFromData(
    data: T.BinaryData,
    options?: T.TextureLoadOptions,
  ): Promise<T.Texture>;
  /** Writes a texture (8-bit RGBA/BGRA or RGBA16Float) as a PNG, e.g. an offscreen render. */
  exportTexture(
    textureId: string,
    options?: T.ScreenshotOptions,
  ): Promise<T.Screenshot>;
  /** Uploads tightly packed texels (or `options.bytesPerRow`-strided rows) into a region. */
  updateTexture(
    textureId: string,
    data: T.BinaryData,
    region?: T.TextureRegion,
    options?: T.TextureTransferOptions,
  ): Promise<void>;
  /** Reads texels back. Works for Shared and Private textures. */
  readTexture(
    textureId: string,
    region?: T.TextureRegion,
    options?: T.TextureTransferOptions,
  ): Promise<ArrayBuffer>;
  generateMipmaps(textureId: string): Promise<void>;
  releaseTexture(textureId: string): Promise<void>;

  // Buffers

  createBuffer(descriptor: T.BufferDescriptor): Promise<T.Buffer>;
  /** `data` must not be empty. */
  createBufferWithData(
    data: T.BinaryData,
    options?: T.BufferDescriptor["options"],
  ): Promise<T.Buffer>;
  updateBuffer(
    bufferId: string,
    data: T.BinaryData,
    offset?: number,
  ): Promise<void>;
  /** Copies the buffer's contents into a new ArrayBuffer (works for Shared and Private buffers). */
  getBufferContents(bufferId: string): Promise<ArrayBuffer>;
  /**
   * Returns an ArrayBuffer that **is** the Shared buffer's memory (no copy, no promise). Reads and
   * writes through a typed array over it go straight to the GPU-visible memory, so per-frame data
   * (e.g. a view's `uniformBufferId`) can be updated without any native call. The mapping keeps the
   * Metal buffer alive until it is garbage-collected, even after `releaseBuffer`. Throws
   * `ERR_INVALID_ARGUMENT` for Private buffers. Writes are not synchronised with GPU work that is
   * already running; the view snapshots `uniformBufferId` per frame, and compute results are
   * complete once `dispatchCompute` resolves.
   */
  mapBuffer(bufferId: string): ArrayBuffer;
  releaseBuffer(bufferId: string): Promise<void>;

  // Samplers, depth-stencil states, heaps, argument buffers, events

  createSamplerState(descriptor: G.SamplerDescriptor): Promise<{ id: string }>;
  releaseSamplerState(samplerId: string): Promise<void>;
  createDepthStencilState(
    descriptor: G.DepthStencilDescriptor,
  ): Promise<{ id: string }>;
  releaseDepthStencilState(depthStencilStateId: string): Promise<void>;
  /**
   * Allocates memory that textures and buffers can be placed in (`heapId` in their descriptors),
   * which makes creating them cheap. Releasing them returns their room to the heap.
   */
  createHeap(descriptor: G.HeapDescriptor): Promise<G.Heap>;
  getHeapInfo(heapId: string): Promise<G.Heap>;
  releaseHeap(heapId: string): Promise<void>;
  /**
   * Writes GPU addresses and resource ids into a buffer that a shader reads as a struct of pointers,
   * textures, samplers and acceleration structures (Metal 3 argument buffers, tier 2). Bind the
   * buffer like any other; the resources it points to are made resident for you.
   */
  createArgumentBuffer(entries: G.ArgumentBufferEntry[]): Promise<T.Buffer>;
  /** A counter that orders GPU submissions among themselves and with JavaScript. */
  createSharedEvent(initialValue?: number): Promise<{ id: string }>;
  getSharedEventValue(eventId: string): Promise<number>;
  /** Sets the value from the CPU, releasing GPU work that waits for it. Values only increase. */
  signalSharedEvent(eventId: string, value: number): Promise<void>;
  /** Resolves with true once the event reaches `value`, or with false after `timeoutMs`. */
  waitForSharedEvent(
    eventId: string,
    value: number,
    timeoutMs?: number,
  ): Promise<boolean>;
  releaseSharedEvent(eventId: string): Promise<void>;

  // Shaders and pipelines

  /**
   * Compiles Metal Shading Language source and returns a library id. Compiler errors reject with
   * `ERR_SHADER_COMPILATION` and include the compiler log.
   */
  createShaderLibrary(
    source: string,
    options?: G.ShaderLibraryOptions,
  ): Promise<string>;
  /** Loads the bytes of a `.metallib`. */
  createShaderLibraryFromData(data: T.BinaryData): Promise<string>;
  /**
   * Loads a `.metallib` or `.mtlpackage` from a `file://` URL, or the app's default library (its
   * compiled `.metal` files) without one.
   */
  loadShaderLibrary(url?: string): Promise<string>;
  /** The `[[function_constant(n)]]` values a function reads. */
  getFunctionConstants(
    libraryId: string,
    functionName: string,
  ): Promise<G.FunctionConstantInfo[]>;
  getShaderLibraryFunctionNames(libraryId: string): Promise<string[]>;
  releaseShaderLibrary(libraryId: string): Promise<void>;
  /** Builds a compute pipeline from a `kernel` function in a library. */
  createComputePipelineState(
    libraryId: string,
    functionName: string,
    options?: G.ComputePipelineOptions,
  ): Promise<T.ComputePipelineState>;
  releaseComputePipelineState(pipelineId: string): Promise<void>;
  /**
   * Encodes one compute dispatch, waits for it to finish, and reports its GPU time.
   * `buffers[i]` is bound at `[[buffer(i)]]`.
   */
  dispatchCompute(
    pipelineId: string,
    buffers: string[],
    threadgroups: T.ThreadSize,
    options?: T.DispatchComputeOptions,
  ): Promise<T.ComputeDispatchResult>;
  /**
   * Encodes several dispatches (each step `repeatCount` times) into one command buffer, runs them
   * in order and resolves once. Use it instead of awaiting `dispatchCompute` in a loop: one native
   * call and one GPU submission for the whole sequence.
   */
  dispatchComputeBatch(steps: T.ComputeStep[]): Promise<T.ComputeBatchResult>;
  /**
   * Builds (and validates) a render pipeline from vertex + fragment functions, or from object, mesh
   * and fragment functions. Draw with it offscreen (`renderPass`, `submitPasses`) or by passing its
   * `id` to `<MunimMetalkitView renderPipelineId>`.
   */
  createRenderPipelineState(
    descriptor: T.ShaderDescriptor,
  ): Promise<T.RenderPipelineState>;
  releaseRenderPipelineState(pipelineId: string): Promise<void>;
  /**
   * A cache of compiled pipelines. Pipelines created with its id are looked up in it and added to
   * it; `serializeBinaryArchive` saves it for the next launch. `fileName` is a file in the caches
   * directory. Rejects with `ERR_UNSUPPORTED` when the file comes from another OS version or GPU:
   * create an empty archive then.
   */
  createBinaryArchive(fileName?: string): Promise<G.BinaryArchive>;
  /** Writes the archive to the caches directory and resolves with its `file://` URL. */
  serializeBinaryArchive(archiveId: string, fileName: string): Promise<string>;
  releaseBinaryArchive(archiveId: string): Promise<void>;

  // Passes

  /**
   * Encodes render, compute, blit, MetalFX and image filter passes into one command buffer, runs
   * them in order and resolves when the GPU is done. Every id and range is checked before anything
   * is encoded.
   */
  submitPasses(
    passes: G.GPUPass[],
    options?: G.SubmitOptions,
  ): Promise<G.SubmitResult>;
  /** `submitPasses` with one render pass: draw into textures, without a view. */
  renderPass(
    pass: Omit<G.RenderPass, "type">,
    options?: G.SubmitOptions,
  ): Promise<G.SubmitResult>;
  /** `submitPasses` with one blit pass: GPU copies, fills and mipmaps. */
  blit(
    operations: G.BlitOperation[],
    options?: G.SubmitOptions,
  ): Promise<G.SubmitResult>;
  /** `submitPasses` with one Metal Performance Shaders image filter. */
  applyImageFilter(
    filter: G.ImageFilter,
    options?: G.SubmitOptions,
  ): Promise<G.SubmitResult>;
  /** `submitPasses` with one MetalFX effect. */
  applyMetalFXEffect(
    inputs: G.MetalFXInputs,
    options?: G.SubmitOptions,
  ): Promise<G.SubmitResult>;
  /**
   * Records compute or draw commands once so that a pass can replay them
   * (`indirectCommandBufferId`) without encoding, or so that a kernel can write them.
   */
  createIndirectCommandBuffer(
    descriptor: G.IndirectCommandBufferDescriptor,
  ): Promise<{ id: string }>;
  releaseIndirectCommandBuffer(indirectCommandBufferId: string): Promise<void>;

  // Ray tracing

  /**
   * Builds a structure that rays can be traced against, from triangles or bounding boxes, or from
   * instances of such structures. Bind its id in `buffers` and trace it in a shader with
   * `intersector` or `intersection_query`. Needs `getMetalCapabilities().raytracing`.
   */
  createAccelerationStructure(
    descriptor: G.AccelerationStructureDescriptor,
  ): Promise<G.AccelerationStructure>;
  /** Updates a `refittable` structure after its vertices or instance transforms changed. */
  refitAccelerationStructure(
    accelerationStructureId: string,
    descriptor: G.AccelerationStructureDescriptor,
  ): Promise<void>;
  releaseAccelerationStructure(accelerationStructureId: string): Promise<void>;

  // MetalFX

  /**
   * Creates a MetalFX scaler or frame interpolator to use with `applyMetalFXEffect` or a
   * `"metalFX"` pass. Temporal effects keep history: use one per image stream.
   */
  createMetalFXEffect(
    descriptor: G.MetalFXEffectDescriptor,
  ): Promise<{ id: string }>;
  releaseMetalFXEffect(effectId: string): Promise<void>;

  // Metal 4 (iOS 26, A14 / M1 and newer; ERR_UNSUPPORTED elsewhere and in the Simulator)

  createTensor(descriptor: G.TensorDescriptor): Promise<G.Tensor>;
  /** Writes tightly packed elements into the tensor or a slice of it. */
  updateTensor(
    tensorId: string,
    data: T.BinaryData,
    slice?: G.TensorSlice,
  ): Promise<void>;
  /** Reads the tensor, or a slice of it, tightly packed. */
  readTensor(tensorId: string, slice?: G.TensorSlice): Promise<ArrayBuffer>;
  releaseTensor(tensorId: string): Promise<void>;
  /** Builds a network from an `.mtlpackage` library for `dispatchMetal4`. */
  createMachineLearningPipelineState(
    descriptor: G.MachineLearningPipelineDescriptor,
  ): Promise<G.MachineLearningPipelineState>;
  releaseMachineLearningPipelineState(pipelineId: string): Promise<void>;
  /**
   * Runs compute kernels and networks in order on an `MTL4CommandQueue`. This is the only way to
   * bind tensors.
   */
  dispatchMetal4(steps: G.Metal4Step[]): Promise<T.ComputeBatchResult>;

  // Metal Performance Shaders

  getImageStatistics(textureId: string): Promise<G.ImageStatistics>;
  getImageHistogram(
    textureId: string,
    options?: G.HistogramOptions,
  ): Promise<G.ImageHistogram>;
  multiplyMatrices(descriptor: G.MatrixMultiplication): Promise<G.GPUTimes>;
  /** Rejects with `ERR_INVALID_ARGUMENT` when the matrix is singular. */
  solveLinearSystem(descriptor: G.LinearSystem): Promise<G.GPUTimes>;
  /** Fast Fourier transform. iOS 17 and newer. */
  fourierTransform(descriptor: G.FourierTransform): Promise<G.GPUTimes>;

  // View control: applies to every mounted MunimMetalkitView

  startRendering(): Promise<void>;
  stopRendering(): Promise<void>;
  pauseRendering(): Promise<void>;
  resumeRendering(): Promise<void>;
  /** Renders one frame on every mounted view. */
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

  /**
   * Captures the most recently mounted MunimMetalkitView as a PNG. Prefer the view ref's
   * `takeScreenshot()` when more than one view is mounted.
   */
  takeScreenshot(options?: T.ScreenshotOptions): Promise<T.Screenshot>;
  getPerformanceInfo(): Promise<T.PerformanceInfo>;

  // Meshes

  createMesh(descriptor: T.MeshDescriptor): Promise<T.Mesh>;
  /**
   * Loads every mesh of an OBJ, PLY, STL or USD (usdz, usdc, usda) file as one mesh, with normals
   * and a submesh per material.
   */
  loadMeshFromURL(url: string): Promise<T.Mesh>;
  loadMeshFromData(
    data: T.BinaryData,
    format: "obj" | "ply" | "stl" | "usdz" | "usdc" | "usda",
  ): Promise<T.Mesh>;
  updateMesh(
    meshId: string,
    descriptor: Partial<T.MeshDescriptor>,
  ): Promise<void>;
  /** Also releases the buffers of a loaded mesh. */
  releaseMesh(meshId: string): Promise<void>;

  // Animations: native clocks that can write into a buffer every frame

  createAnimation(descriptor: T.AnimationDescriptor): Promise<T.Animation>;
  /** The animation's current state. */
  getAnimation(animationId: string): Promise<T.Animation>;
  /** Starts, resumes after a pause, or plays again after the end. */
  startAnimation(animationId: string): Promise<void>;
  pauseAnimation(animationId: string): Promise<void>;
  /** Stops and goes back to the start. */
  stopAnimation(animationId: string): Promise<void>;
  setAnimationTime(animationId: string, time: number): Promise<void>;
  releaseAnimation(animationId: string): Promise<void>;

  // Scenes: `setScene`, `updateCamera` and `updateLighting` apply to every mounted view. Prefer the
  // view's `scene`, `camera` and `lighting` props when views differ. `null` clears.

  setScene(scene: T.SceneDescriptor | null): Promise<void>;
  updateCamera(camera: T.CameraDescriptor | null): Promise<void>;
  updateLighting(lighting: T.LightingDescriptor | null): Promise<void>;
  /** Renders a scene into a texture, without a view. */
  renderScene(descriptor: T.SceneRenderDescriptor): Promise<void>;

  // 2D canvas: Core Graphics drawing into the memory of a Metal texture. Calls run in order.
  // A `style` can be left out after `setLineStyle` / `setBrushStyle` (lines and paths),
  // `setFillStyle` (shapes) or `setTextStyle`.

  /** Defaults to `BGRA8Unorm`; also `RGBA8Unorm` and the sRGB variants. Starts transparent. */
  createCanvas2D(
    width: number,
    height: number,
    pixelFormat?: T.MTLPixelFormat,
  ): Promise<T.Canvas2D>;
  releaseCanvas2D(canvasId: string): Promise<void>;
  /** Clears the active layer, to transparent or to a color. */
  clearCanvas2D(canvasId: string, backgroundColor?: T.Color2D): Promise<void>;
  drawLine2D(
    canvasId: string,
    start: T.Point2D,
    end: T.Point2D,
    style?: T.LineStyle | T.BrushStyle,
  ): Promise<void>;
  /** Fills with a `FillStyle`, strokes with a `LineStyle`. */
  drawRectangle2D(
    canvasId: string,
    rect: T.Rectangle2D,
    style?: T.FillStyle | T.LineStyle,
  ): Promise<void>;
  drawCircle2D(
    canvasId: string,
    circle: T.Circle2D,
    style?: T.FillStyle | T.LineStyle,
  ): Promise<void>;
  drawEllipse2D(
    canvasId: string,
    ellipse: T.Ellipse2D,
    style?: T.FillStyle | T.LineStyle,
  ): Promise<void>;
  drawPath2D(
    canvasId: string,
    path: T.Path2D,
    style?: T.LineStyle | T.BrushStyle | T.FillStyle,
  ): Promise<void>;
  /** `position` is where the alignment and the baseline meet. Line breaks start new lines. */
  drawText2D(
    canvasId: string,
    text: string,
    position: T.Point2D,
    style?: T.TextStyle,
  ): Promise<void>;
  measureText2D(
    text: string,
    style?: T.TextStyle,
  ): Promise<{ width: number; height: number }>;
  /** Draws (a part of) an 8-bit RGBA/BGRA or RGBA16Float texture. */
  drawImage2D(
    canvasId: string,
    imageTextureId: string,
    destination: T.Rectangle2D,
    source?: T.Rectangle2D,
  ): Promise<void>;
  /** Draws another canvas onto the active layer. */
  compositeCanvas2D(
    canvasId: string,
    sourceCanvasId: string,
    operation?: T.CompositeOperation2D,
  ): Promise<void>;
  /** Saves the transform and the styles. */
  saveCanvas2D(canvasId: string): Promise<void>;
  restoreCanvas2D(canvasId: string): Promise<void>;
  translateCanvas2D(canvasId: string, x: number, y: number): Promise<void>;
  /** Radians, clockwise. */
  rotateCanvas2D(canvasId: string, angle: number): Promise<void>;
  scaleCanvas2D(canvasId: string, x: number, y: number): Promise<void>;
  /** `[a, b, c, d, tx, ty]`, replacing the current transform. */
  setTransformCanvas2D(canvasId: string, matrix: number[]): Promise<void>;
  /** Adds a transparent layer on top. Drawing goes to the active layer. */
  createDrawingLayer(canvasId: string, name: string): Promise<T.DrawingLayer>;
  /** Bottom to top. The first one, "Background", exists from the start. */
  getDrawingLayers(canvasId: string): Promise<T.DrawingLayer[]>;
  deleteDrawingLayer(canvasId: string, layerId: string): Promise<void>;
  setActiveLayer(canvasId: string, layerId: string): Promise<void>;
  setLayerOpacity(
    canvasId: string,
    layerId: string,
    opacity: number,
  ): Promise<void>;
  setLayerBlendMode(
    canvasId: string,
    layerId: string,
    blendMode: T.CompositeOperation2D,
  ): Promise<void>;
  toggleLayerVisibility(canvasId: string, layerId: string): Promise<void>;
  /** Style of lines and paths drawn without one (replaces `setLineStyle`). */
  setBrushStyle(canvasId: string, style: T.BrushStyle): Promise<void>;
  /** Style of lines and paths drawn without one (replaces `setBrushStyle`). */
  setLineStyle(canvasId: string, style: T.LineStyle): Promise<void>;
  setFillStyle(canvasId: string, style: T.FillStyle): Promise<void>;
  setTextStyle(canvasId: string, style: T.TextStyle): Promise<void>;
  /**
   * Scales the contents to a new size. The texture keeps its id but is a new object: a view that
   * shows it picks it up when its props next change.
   */
  resizeCanvas2D(
    canvasId: string,
    width: number,
    height: number,
  ): Promise<void>;
  cropCanvas2D(canvasId: string, rect: T.Rectangle2D): Promise<void>;
  flipCanvas2D(
    canvasId: string,
    horizontal: boolean,
    vertical: boolean,
  ): Promise<void>;
  /** `webp` rejects with `ERR_UNSUPPORTED` on systems that cannot write it. */
  exportCanvas2D(
    canvasId: string,
    format?: "png" | "jpg" | "webp" | "heic",
  ): Promise<ArrayBuffer>;
  /** Decodes an image file and draws it at its size. `position` defaults to the top-left corner. */
  importImageToCanvas2D(
    canvasId: string,
    imageData: T.BinaryData,
    position?: T.Point2D,
  ): Promise<void>;
  getCanvas2DPixel(canvasId: string, x: number, y: number): Promise<T.Color2D>;
  setCanvas2DPixel(
    canvasId: string,
    x: number,
    y: number,
    color: T.Color2D,
  ): Promise<void>;
  /** All pixels: packed rows in the canvas' pixel format, colors premultiplied. */
  getCanvas2DData(canvasId: string): Promise<ArrayBuffer>;
  setCanvas2DData(canvasId: string, data: T.BinaryData): Promise<void>;
}

const native =
  NitroModules.createHybridObject<MunimMetalkitSpec>("MunimMetalkit");

function nullable<T>(value: T | undefined): T | null {
  return value === undefined ? null : value;
}

function toDeviceInfo(info: NativeDeviceInfo): T.DeviceInfo {
  const { width, height, depth } = info.maxThreadsPerThreadgroup;
  return {
    name: info.name,
    maxThreadsPerGroup: width,
    maxThreadsPerThreadgroup: { width, height, depth },
    maxThreadgroupMemoryLength: info.maxThreadgroupMemoryLength,
    maxBufferLength: info.maxBufferLength,
    recommendedMaxWorkingSetSize: info.recommendedMaxWorkingSetSize,
    hasUnifiedMemory: info.hasUnifiedMemory,
    gpuFamilies: [...info.gpuFamilies],
  };
}

function toCapabilities(caps: NativeMetalCapabilities): T.MetalCapabilities {
  const result: T.MetalCapabilities = {
    osVersion: caps.osVersion,
    compiledWithMetal4SDK: caps.compiledWithMetal4SDK,
    appleGPUFamily: nullable(caps.appleGPUFamily),
    metal3: caps.metal3,
    metal4: caps.metal4,
    mtl4CommandQueue: caps.mtl4CommandQueue,
    mtl4Compiler: caps.mtl4Compiler,
    tensors: caps.tensors,
    residencySets: caps.residencySets,
    raytracing: caps.raytracing,
    metalFXSpatial: caps.metalFXSpatial,
    metalFXTemporal: caps.metalFXTemporal,
    metalFXFrameInterpolation: caps.metalFXFrameInterpolation,
    meshShaders: caps.meshShaders,
    nonUniformThreadgroups: caps.nonUniformThreadgroups,
    metalFXDenoisedScaling: caps.metalFXDenoisedScaling,
    argumentBuffers: caps.argumentBuffers,
    gpuTimestamps: caps.gpuTimestamps,
    performanceShaders: caps.performanceShaders,
    bcTextureCompression: caps.bcTextureCompression,
  };
  if (caps.unsupportedReason !== undefined) {
    result.unsupportedReason = caps.unsupportedReason;
  }
  return result;
}

function toBuffer(buffer: NativeBuffer): T.Buffer {
  return {
    ...buffer,
    storageMode: buffer.storageMode as T.Buffer["storageMode"],
  };
}

function toDispatchResult(
  result: NativeComputeDispatchResult,
): T.ComputeDispatchResult {
  return {
    gpuTimeMs: nullable(result.gpuTimeMs),
    cpuTimeMs: result.cpuTimeMs,
    threadgroups: { ...result.threadgroups },
    threadsPerThreadgroup: { ...result.threadsPerThreadgroup },
  };
}

function toPerformanceInfo(info: NativePerformanceInfo): T.PerformanceInfo {
  const result: T.PerformanceInfo = {
    frameTime: info.stats.frameTime,
    fps: info.stats.fps,
    gpuFrameTime: nullable(info.stats.gpuFrameTime),
    lastComputeGpuTime: nullable(info.stats.lastComputeGpuTime),
    framesRendered: info.stats.framesRendered,
    drawCallCount: info.stats.drawCallCount,
    triangleCount: info.stats.triangleCount,
    resourceCounts: { ...info.resourceCounts },
  };
  if (info.deviceName !== undefined) result.deviceName = info.deviceName;
  if (info.recommendedMaxWorkingSetSize !== undefined) {
    result.recommendedMaxWorkingSetSize = info.recommendedMaxWorkingSetSize;
  }
  if (info.currentAllocatedSize !== undefined) {
    result.currentAllocatedSize = info.currentAllocatedSize;
  }
  return result;
}

type Arguments = readonly unknown[];

// The public arguments are the native ones, so these methods need no code of their own.
const invokeMethods = Object.fromEntries([
  ...INVOKE_METHOD_NAMES.map((name) => [
    name,
    (...args: Arguments) => call(() => invoke(native, name, args)),
  ]),
  ...INVOKE_BYTES_METHOD_NAMES.map((name) => [
    name,
    (...args: Arguments) => call(() => invokeBytes(native, name, args)),
  ]),
]);

function submit(pass: G.GPUPass, options?: G.SubmitOptions) {
  return call(() =>
    invoke<G.SubmitResult>(native, "submitPasses", [[pass], options]),
  );
}

const MunimMetalkit = {
  ...invokeMethods,

  PI: Math.PI,

  addListener: () => ({ remove() {} }),
  removeListener() {},
  removeAllListeners() {},
  emit() {},
  listenerCount: () => 0,

  isMetalAvailable: () => native.isMetalAvailable(),
  getDeviceInfo: () =>
    call(async () => toDeviceInfo(await native.getDeviceInfo())),
  getMetalCapabilities: () =>
    call(async () => toCapabilities(await native.getMetalCapabilities())),

  updateTexture: (
    textureId: string,
    data: T.BinaryData,
    region?: T.TextureRegion,
    options?: T.TextureTransferOptions,
  ) =>
    call(() =>
      native.updateTexture(textureId, toArrayBuffer(data), region, options),
    ),
  readTexture: (
    textureId: string,
    region?: T.TextureRegion,
    options?: T.TextureTransferOptions,
  ) => call(() => native.readTexture(textureId, region, options)),
  generateMipmaps: (textureId: string) =>
    call(() => native.generateMipmaps(textureId)),
  releaseTexture: (textureId: string) =>
    call(() => native.releaseTexture(textureId)),

  createBufferWithData: (
    data: T.BinaryData,
    options?: T.BufferDescriptor["options"],
  ) =>
    call(async () =>
      toBuffer(await native.createBufferWithData(toArrayBuffer(data), options)),
    ),
  updateBuffer: (bufferId: string, data: T.BinaryData, offset?: number) =>
    call(() => native.updateBuffer(bufferId, toArrayBuffer(data), offset)),
  getBufferContents: (bufferId: string) =>
    call(() => native.getBufferContents(bufferId)),
  mapBuffer: (bufferId: string) => callSync(() => native.mapBuffer(bufferId)),
  releaseBuffer: (bufferId: string) =>
    call(() => native.releaseBuffer(bufferId)),

  getShaderLibraryFunctionNames: (libraryId: string) =>
    call(async () => [
      ...(await native.getShaderLibraryFunctionNames(libraryId)),
    ]),
  releaseShaderLibrary: (libraryId: string) =>
    call(() => native.releaseShaderLibrary(libraryId)),
  releaseComputePipelineState: (pipelineId: string) =>
    call(() => native.releaseComputePipelineState(pipelineId)),
  dispatchCompute: (
    pipelineId: string,
    buffers: string[],
    threadgroups: T.ThreadSize,
    options?: T.DispatchComputeOptions,
  ) =>
    call(async () =>
      toDispatchResult(
        await native.dispatchCompute(
          pipelineId,
          buffers,
          threadgroups,
          options,
        ),
      ),
    ),
  releaseRenderPipelineState: (pipelineId: string) =>
    call(() => native.releaseRenderPipelineState(pipelineId)),

  renderPass: (pass: Omit<G.RenderPass, "type">, options?: G.SubmitOptions) =>
    submit({ ...pass, type: "render" }, options),
  blit: (operations: G.BlitOperation[], options?: G.SubmitOptions) =>
    submit({ type: "blit", operations }, options),
  applyImageFilter: (filter: G.ImageFilter, options?: G.SubmitOptions) =>
    submit({ ...filter, type: "imageFilter" }, options),
  applyMetalFXEffect: (inputs: G.MetalFXInputs, options?: G.SubmitOptions) =>
    submit({ ...inputs, type: "metalFX" }, options),
  // JSON has no Infinity.
  createAnimation: (descriptor: T.AnimationDescriptor) =>
    call(() =>
      invoke<T.Animation>(native, "createAnimation", [
        {
          ...descriptor,
          repeatCount:
            descriptor.repeatCount === Infinity ? -1 : descriptor.repeatCount,
        },
      ]),
    ),

  startRendering: () => call(() => native.startRendering()),
  stopRendering: () => call(() => native.stopRendering()),
  pauseRendering: () => call(() => native.pauseRendering()),
  resumeRendering: () => call(() => native.resumeRendering()),
  setNeedsDisplay: () => call(() => native.setNeedsDisplay()),
  setPreferredFramesPerSecond: (fps: number) =>
    call(() => native.setPreferredFramesPerSecond(fps)),
  setClearColor: (red: number, green: number, blue: number, alpha: number) =>
    call(() => native.setClearColor(red, green, blue, alpha)),
  setDrawableSize: (width: number, height: number) =>
    call(() => native.setDrawableSize(width, height)),

  takeScreenshot: (options?: T.ScreenshotOptions) =>
    call(async () => toScreenshot(await native.takeScreenshot(options))),
  getPerformanceInfo: () =>
    call(async () => toPerformanceInfo(await native.getPerformanceInfo())),
} as unknown as MunimMetalkitModule;

export default MunimMetalkit;
