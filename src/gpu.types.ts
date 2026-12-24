import type {
  BinaryData,
  BufferDescriptor,
  MTLCullMode,
  MTLFillMode,
  MTLPixelFormat,
  MTLPrimitiveType,
  MTLWinding,
  TextureDescriptor,
  ThreadSize,
} from "./MunimMetalkit.types";

// Types of the descriptor-driven API: shader options, passes, ray tracing, MetalFX, Metal 4 and
// Metal Performance Shaders.

export type MTLCompareFunction =
  | "Never"
  | "Less"
  | "Equal"
  | "LessEqual"
  | "Greater"
  | "NotEqual"
  | "GreaterEqual"
  | "Always";

export type MTLIndexType = "UInt16" | "UInt32";

export type RGBA = {
  red: number;
  green: number;
  blue: number;
  alpha?: number;
};

// Shader libraries and pipelines

export type ShaderLibraryOptions = {
  /** Defaults to the newest version the OS supports. 4.0 needs iOS 26, 4.1 iOS 27. */
  languageVersion?: "2.4" | "3.0" | "3.1" | "3.2" | "4.0" | "4.1";
  /** Floating-point optimisations. Before iOS 18, `Relaxed` behaves like `Fast`. */
  mathMode?: "Safe" | "Relaxed" | "Fast";
  preprocessorMacros?: Record<string, string | number | boolean>;
  optimizationLevel?: "Default" | "Size";
  /** Keep `[[position, invariant]]` results identical across pipelines. */
  preserveInvariance?: boolean;
  /** Allow `os_log` in shaders (iOS 18). */
  enableLogging?: boolean;
  /** `"metal4"` compiles with an `MTL4Compiler` (iOS 26). */
  compiler?: "default" | "metal4";
};

/**
 * Values for `[[function_constant(n)]]` declarations, by name. The type comes from the shader:
 * numbers and booleans for scalars, arrays for vectors.
 */
export type FunctionConstants = Record<
  string,
  number | boolean | number[] | boolean[]
>;

export type FunctionConstantInfo = {
  name: string;
  index: number;
  /** MSL type, e.g. `"float"`, `"uint"`, `"bool"`, `"float4"`. */
  type: string;
  required: boolean;
};

export type ComputePipelineOptions = {
  constants?: FunctionConstants;
  label?: string;
  /** Look the pipeline up in this archive, and add it when it is missing. */
  binaryArchiveId?: string;
  /** Needed to use the pipeline in `createIndirectCommandBuffer`. */
  supportIndirectCommandBuffers?: boolean;
  threadGroupSizeIsMultipleOfThreadExecutionWidth?: boolean;
  maxTotalThreadsPerThreadgroup?: number;
  /** `"metal4"` builds the pipeline with an `MTL4Compiler` (iOS 26). */
  compiler?: "default" | "metal4";
};

export type BinaryArchive = {
  id: string;
  /** False when `fileName` did not exist yet and the archive starts empty. */
  loadedFromDisk: boolean;
};

// Samplers, depth-stencil states, heaps, argument buffers

export type SamplerAddressMode =
  | "ClampToEdge"
  | "Repeat"
  | "MirrorRepeat"
  | "ClampToZero"
  | "MirrorClampToEdge"
  | "ClampToBorderColor";

export type SamplerDescriptor = {
  /** Defaults to `Nearest`. */
  minFilter?: "Nearest" | "Linear";
  /** Defaults to `Nearest`. */
  magFilter?: "Nearest" | "Linear";
  /** Defaults to `NotMipmapped`. */
  mipFilter?: "NotMipmapped" | "Nearest" | "Linear";
  addressModeU?: SamplerAddressMode;
  addressModeV?: SamplerAddressMode;
  addressModeW?: SamplerAddressMode;
  /** 1 to 16. */
  maxAnisotropy?: number;
  lodMinClamp?: number;
  lodMaxClamp?: number;
  /** For `sample_compare` (shadow maps). */
  compareFunction?: MTLCompareFunction;
  normalizedCoordinates?: boolean;
  borderColor?: "TransparentBlack" | "OpaqueBlack" | "OpaqueWhite";
};

export type StencilOperation =
  | "Keep"
  | "Zero"
  | "Replace"
  | "IncrementClamp"
  | "DecrementClamp"
  | "Invert"
  | "IncrementWrap"
  | "DecrementWrap";

export type StencilDescriptor = {
  compareFunction?: MTLCompareFunction;
  stencilFailureOperation?: StencilOperation;
  depthFailureOperation?: StencilOperation;
  depthStencilPassOperation?: StencilOperation;
  readMask?: number;
  writeMask?: number;
};

export type DepthStencilDescriptor = {
  /** Defaults to `Always`. */
  depthCompareFunction?: MTLCompareFunction;
  depthWriteEnabled?: boolean;
  frontFaceStencil?: StencilDescriptor;
  /** Defaults to `frontFaceStencil`. */
  backFaceStencil?: StencilDescriptor;
};

export type HeapDescriptor = {
  /** Bytes. Added to what `textures` and `buffers` need. */
  size?: number;
  /** Defaults to `Private`. */
  storageMode?: "Shared" | "Private";
  /** Defaults to true, so Metal orders the work that uses the heap's resources. */
  hazardTracking?: boolean;
  /** Make room for textures created with these descriptors. */
  textures?: TextureDescriptor[];
  /** Make room for buffers of these lengths. */
  buffers?: Pick<BufferDescriptor, "length">[];
};

export type Heap = {
  id: string;
  size: number;
  usedSize: number;
  maxAvailableSize: number;
  currentAllocatedSize: number;
  storageMode: "Shared" | "Private";
};

/**
 * One 8-byte member of an argument buffer, in the order of the shader's struct: a pointer, texture,
 * sampler, acceleration structure or `command_buffer`.
 */
export type ArgumentBufferEntry =
  | { bufferId: string; offset?: number; readOnly?: boolean }
  | { textureId: string; readOnly?: boolean }
  | { samplerId: string }
  | { accelerationStructureId: string }
  | { indirectCommandBufferId: string };

export type TextureViewDescriptor = {
  textureId: string;
  /** Other formats than the sRGB twin need the `PixelFormatView` usage. */
  pixelFormat?: MTLPixelFormat;
  textureType?: TextureType;
  mipmapLevel?: number;
  mipmapLevelCount?: number;
  slice?: number;
  sliceCount?: number;
  /** Channel sources for red, green, blue and alpha. */
  swizzle?: [TextureSwizzle, TextureSwizzle, TextureSwizzle, TextureSwizzle];
};

export type TextureSwizzle =
  "Red" | "Green" | "Blue" | "Alpha" | "Zero" | "One";

export type TextureType =
  | "1D"
  | "2D"
  | "2DArray"
  | "2DMultisample"
  | "2DMultisampleArray"
  | "3D"
  | "Cube"
  | "CubeArray"
  /** A `texture_buffer` over a buffer (`bufferId`). */
  | "TextureBuffer";

// Bindings and passes

/** Resources bound for a compute step or a draw. The indices are those of the view's bindings. */
export type ResourceBindings = {
  /**
   * `buffers[i]` is bound at `[[buffer(i)]]` in every stage: a buffer, an argument buffer or an
   * acceleration structure id. `null` leaves the slot empty. At most 29.
   */
  buffers?: (string | null)[];
  /** Byte offsets into `buffers`. */
  bufferOffsets?: number[];
  /** Bound at `[[texture(i)]]` in every stage. */
  textures?: (string | null)[];
  /** `createSamplerState` ids bound at `[[sampler(i)]]` in every stage. */
  samplers?: (string | null)[];
  /** Raw bytes bound at `[[buffer(UNIFORMS_INDEX)]]` (29) in every stage. */
  uniforms?: BinaryData;
};

export type ComputePass = {
  type: "compute";
  label?: string;
  steps: ComputePassStep[];
  /** Let the steps overlap on the GPU. Only when none depends on another. */
  concurrent?: boolean;
};

/** Give exactly one of `threadgroups`, `threads`, `indirectBufferId`, `indirectCommandBufferId`. */
export type ComputePassStep = ResourceBindings & {
  /** Required except with `indirectCommandBufferId`. */
  pipelineId?: string;
  threadgroups?: ThreadSize;
  threads?: ThreadSize;
  threadsPerThreadgroup?: ThreadSize;
  /** Lengths of `[[threadgroup(i)]]` memory, multiples of 16. */
  threadgroupMemoryLengths?: number[];
  /** Threadgroup counts come from this buffer: three UInt32. */
  indirectBufferId?: string;
  indirectBufferOffset?: number;
  indirectCommandBufferId?: string;
  /** Commands of the indirect command buffer to run. Defaults to all. */
  commandCount?: number;
  repeatCount?: number;
};

export type LoadAction = "Clear" | "Load" | "DontCare";
export type StoreAction =
  "Store" | "DontCare" | "MultisampleResolve" | "StoreAndMultisampleResolve";

export type ColorAttachment = {
  /** A texture with the `RenderTarget` usage. */
  textureId: string;
  level?: number;
  /** Array slice or cube face. */
  slice?: number;
  /** Depth plane of a 3D texture. */
  depthPlane?: number;
  /** Defaults to `Clear`. */
  loadAction?: LoadAction;
  /** Defaults to `Store`, or `MultisampleResolve` with a `resolveTextureId`. */
  storeAction?: StoreAction;
  /** Defaults to opaque black. */
  clearColor?: RGBA;
  /** Single-sampled texture that receives a multisample attachment's resolved pixels. */
  resolveTextureId?: string;
  resolveLevel?: number;
  resolveSlice?: number;
};

export type DepthAttachment = {
  /**
   * Without a texture the pass uses transient tile memory (`Depth32Float`), which costs no memory
   * bandwidth and cannot be read afterwards.
   */
  textureId?: string;
  level?: number;
  slice?: number;
  loadAction?: LoadAction;
  storeAction?: "Store" | "DontCare";
  /** Defaults to 1. */
  clearDepth?: number;
};

export type StencilAttachment = Omit<DepthAttachment, "clearDepth"> & {
  /** Defaults to 0. */
  clearStencil?: number;
};

export type DrawCall = ResourceBindings & {
  /** Required except with `indirectCommandBufferId`. */
  pipelineId?: string;
  /** Defaults to `Triangle`. */
  primitiveType?: MTLPrimitiveType;
  vertexStart?: number;
  /** Defaults to 3. */
  vertexCount?: number;
  instanceCount?: number;
  baseInstance?: number;
  /** Draws indexed primitives. */
  indexBufferId?: string;
  indexBufferOffset?: number;
  /** Defaults to `UInt32`. */
  indexType?: MTLIndexType;
  /** Defaults to the rest of the index buffer. */
  indexCount?: number;
  baseVertex?: number;
  /** Draw arguments come from this buffer (`MTLDraw[Indexed]PrimitivesIndirectArguments`). */
  indirectBufferId?: string;
  indirectBufferOffset?: number;
  indirectCommandBufferId?: string;
  commandCount?: number;
  /** A mesh from `createMesh` / `loadMesh...`; its vertex buffers are bound from index 0. */
  meshId?: string;
  /** Mesh pipelines: threadgroups of the object stage (or of the mesh stage without one). */
  meshThreadgroups?: ThreadSize;
  objectThreadsPerThreadgroup?: ThreadSize;
  meshThreadsPerThreadgroup?: ThreadSize;
  /** From `createDepthStencilState`. Without one, depth and stencil are neither tested nor written. */
  depthStencilStateId?: string;
  stencilReference?: number;
  cullMode?: MTLCullMode;
  frontFacingWinding?: MTLWinding;
  fillMode?: MTLFillMode;
  depthClipMode?: "Clip" | "Clamp";
  depthBias?: { bias?: number; slopeScale?: number; clamp?: number };
  viewport?: {
    x?: number;
    y?: number;
    width: number;
    height: number;
    near?: number;
    far?: number;
  };
  scissorRect?: { x?: number; y?: number; width: number; height: number };
  blendColor?: RGBA;
};

export type RenderPass = {
  type: "render";
  label?: string;
  colorAttachments?: ColorAttachment[];
  depthAttachment?: DepthAttachment;
  stencilAttachment?: StencilAttachment;
  /**
   * Render with this many samples into transient memory and resolve into the (single-sampled)
   * color attachments. The pipelines need the same `sampleCount`.
   */
  sampleCount?: number;
  /** Size of a pass without color attachments. */
  width?: number;
  height?: number;
  /** Layers for `[[render_target_array_index]]`. */
  renderTargetArrayLength?: number;
  draws?: DrawCall[];
};

type BlitOrigin = { x?: number; y?: number; z?: number };

export type BlitOperation =
  | {
      type: "copyBuffer";
      sourceId: string;
      destinationId: string;
      sourceOffset?: number;
      destinationOffset?: number;
      size?: number;
    }
  | {
      type: "fillBuffer";
      destinationId: string;
      destinationOffset?: number;
      size?: number;
      /** 0 to 255. Defaults to 0. */
      value?: number;
    }
  | {
      type: "copyTexture";
      sourceId: string;
      destinationId: string;
      sourceSlice?: number;
      sourceLevel?: number;
      sourceOrigin?: BlitOrigin;
      destinationSlice?: number;
      destinationLevel?: number;
      destinationOrigin?: BlitOrigin;
      region?: ThreadSize;
    }
  | {
      type: "copyBufferToTexture";
      sourceId: string;
      destinationId: string;
      sourceOffset?: number;
      bytesPerRow?: number;
      destinationSlice?: number;
      destinationLevel?: number;
      destinationOrigin?: BlitOrigin;
      region?: ThreadSize;
    }
  | {
      type: "copyTextureToBuffer";
      sourceId: string;
      destinationId: string;
      sourceSlice?: number;
      sourceLevel?: number;
      sourceOrigin?: BlitOrigin;
      destinationOffset?: number;
      bytesPerRow?: number;
      region?: ThreadSize;
    }
  | { type: "generateMipmaps"; destinationId: string };

export type BlitPass = {
  type: "blit";
  label?: string;
  operations: BlitOperation[];
};

/** One Metal Performance Shaders image kernel. */
export type ImageFilter = {
  filter:
    | "GaussianBlur"
    | "Box"
    | "Tent"
    | "Median"
    | "Sobel"
    | "Laplacian"
    | "Canny"
    | "Convolution"
    | "Dilate"
    | "Erode"
    | "AreaMax"
    | "AreaMin"
    | "ThresholdBinary"
    | "ThresholdBinaryInverse"
    | "ThresholdTruncate"
    | "ThresholdToZero"
    | "ThresholdToZeroInverse"
    /** Scale to the destination's size. */
    | "LanczosScale"
    | "BilinearScale"
    | "Integral";
  /** Needs the `ShaderRead` usage. */
  sourceTextureId: string;
  /** Needs the `ShaderWrite` usage; not the source texture. */
  destinationTextureId: string;
  /** `GaussianBlur` (default 2) and `Canny` (default 1.41). */
  sigma?: number;
  /** Odd. Defaults to 3. */
  kernelWidth?: number;
  /** Defaults to `kernelWidth`. */
  kernelHeight?: number;
  /** `Convolution` weights, or `Dilate` / `Erode` probe values, row by row. */
  weights?: number[];
  bias?: number;
  /** Threshold filters, on luminance. Defaults to 0.5. */
  threshold?: number;
  /** Defaults to 1. */
  maximumValue?: number;
  /** `Canny`. */
  lowThreshold?: number;
  highThreshold?: number;
  /** How pixels outside the source are read. */
  edgeMode?: "Zero" | "Clamp";
};

export type ImageFilterPass = ImageFilter & {
  type: "imageFilter";
  label?: string;
};

export type MetalFXPass = MetalFXInputs & { type: "metalFX"; label?: string };

export type GPUPass =
  ComputePass | RenderPass | BlitPass | ImageFilterPass | MetalFXPass;

export type EventValue = { eventId: string; value: number };

export type SubmitOptions = {
  /** Start once every event has reached its value. */
  waitFor?: EventValue[];
  /** Set these events when the passes have finished. */
  signal?: EventValue[];
  /**
   * Measure each compute, render and blit pass with GPU timestamps. Rejects with
   * `ERR_UNSUPPORTED` when `getMetalCapabilities().gpuTimestamps` is false.
   */
  profile?: boolean;
};

export type SubmitResult = {
  /** GPU time of the whole command buffer. */
  gpuTimeMs: number | null;
  /** Time from commit to completion. */
  cpuTimeMs: number;
  passes: {
    type: GPUPass["type"];
    label?: string;
    /** Only with `profile`, and null for MetalFX and image filter passes. */
    gpuTimeMs: number | null;
  }[];
};

// Indirect command buffers

type IndirectBindings = Pick<ResourceBindings, "buffers" | "bufferOffsets"> & {
  /** Created with `supportIndirectCommandBuffers: true`. */
  pipelineId: string;
};

export type IndirectComputeCommand = IndirectBindings & {
  threadgroups?: ThreadSize;
  threads?: ThreadSize;
  threadsPerThreadgroup?: ThreadSize;
  /** Wait for the commands before this one. Defaults to true. */
  barrier?: boolean;
};

export type IndirectRenderCommand = IndirectBindings &
  Pick<
    DrawCall,
    | "primitiveType"
    | "vertexStart"
    | "vertexCount"
    | "instanceCount"
    | "baseInstance"
    | "indexBufferId"
    | "indexBufferOffset"
    | "indexType"
    | "indexCount"
    | "baseVertex"
  >;

export type IndirectCommandBufferDescriptor = {
  /** Capacity. Leave room for a kernel to encode more. Defaults to the number of commands. */
  maxCommandCount?: number;
  maxBufferBindCount?: number;
} & (
  | { type: "Compute"; commands?: IndirectComputeCommand[] }
  | { type: "Render"; commands?: IndirectRenderCommand[] }
);

// Ray tracing

export type TriangleGeometry = {
  type?: "Triangles";
  vertexBufferId: string;
  vertexBufferOffset?: number;
  /** Defaults to the size of `vertexFormat`. */
  vertexStride?: number;
  vertexCount?: number;
  /** Defaults to `Float3`. */
  vertexFormat?: "Float2" | "Float3" | "Float4" | "Half3" | "Half4";
  indexBufferId?: string;
  indexBufferOffset?: number;
  indexType?: MTLIndexType;
  triangleCount?: number;
  /** Defaults to true. */
  opaque?: boolean;
  intersectionFunctionTableOffset?: number;
};

/** Boxes (`packed_float3` min, `packed_float3` max) your shader intersects itself. */
export type BoundingBoxGeometry = {
  type: "BoundingBoxes";
  boundingBoxBufferId: string;
  boundingBoxBufferOffset?: number;
  /** Defaults to 24. */
  boundingBoxStride?: number;
  boundingBoxCount?: number;
  opaque?: boolean;
  intersectionFunctionTableOffset?: number;
};

export type AccelerationStructureInstance = {
  /** A structure built from geometries. */
  accelerationStructureId: string;
  /** 12 numbers: three basis columns, then the translation (`MTLPackedFloat4x3`). */
  transform?: number[];
  /** Tested against the ray's instance mask. Defaults to 0xff. */
  mask?: number;
  /** Read in the shader as `user_instance_id`. Defaults to the instance's index. */
  userId?: number;
  opaque?: boolean;
  disableTriangleCulling?: boolean;
  frontFacingWinding?: MTLWinding;
  intersectionFunctionTableOffset?: number;
};

export type AccelerationStructureDescriptor = {
  /** Allow `refitAccelerationStructure` (and skip compaction). */
  refittable?: boolean;
  /** Build faster, trace slower. */
  preferFastBuild?: boolean;
  /** Shrink the structure after building. Defaults to true. */
  compact?: boolean;
} & (
  | { geometries: (TriangleGeometry | BoundingBoxGeometry)[] }
  | { instances: AccelerationStructureInstance[] }
);

export type AccelerationStructure = {
  id: string;
  type: "Geometries" | "Instances";
  size: number;
  /** Size before compaction. */
  builtSize: number;
};

// MetalFX

export type MetalFXEffectDescriptor = {
  /**
   * - `SpatialScaler`: upscale one image.
   * - `TemporalScaler`: anti-alias and upscale from jittered frames, depth and motion vectors.
   * - `TemporalDenoisedScaler`: the same for noisy ray-traced frames (iOS 26).
   * - `FrameInterpolator`: a frame between two rendered ones (iOS 26).
   */
  type:
    | "SpatialScaler"
    | "TemporalScaler"
    | "TemporalDenoisedScaler"
    | "FrameInterpolator";
  inputWidth: number;
  inputHeight: number;
  outputWidth: number;
  outputHeight: number;
  /** Defaults to `RGBA16Float`. */
  colorPixelFormat?: MTLPixelFormat;
  /** Defaults to `colorPixelFormat`. */
  outputPixelFormat?: MTLPixelFormat;
  /** Defaults to `Depth32Float`. */
  depthPixelFormat?: MTLPixelFormat;
  /** Defaults to `RG16Float`. */
  motionPixelFormat?: MTLPixelFormat;
  /** `SpatialScaler`. Defaults to what suits the color format. */
  colorProcessingMode?: "Perceptual" | "Linear" | "HDR";
  autoExposure?: boolean;
  /** `TemporalScaler`: use a reactive mask of this format (iOS 17.4). */
  reactiveMaskPixelFormat?: MTLPixelFormat;
  /** `TemporalDenoisedScaler`. Default `RGBA8Unorm`. */
  diffuseAlbedoPixelFormat?: MTLPixelFormat;
  /** Default `RGBA8Unorm`. */
  specularAlbedoPixelFormat?: MTLPixelFormat;
  /** Default `RGBA16Float`. */
  normalPixelFormat?: MTLPixelFormat;
  /** Default `R8Unorm`. */
  roughnessPixelFormat?: MTLPixelFormat;
  /** `FrameInterpolator`: format of the separately rendered UI, if any. */
  uiPixelFormat?: MTLPixelFormat;
  /** `FrameInterpolator`: the temporal scaler effect that produced the color frames. */
  scalerId?: string;
};

/** The textures and camera values of one frame. */
export type MetalFXInputs = {
  effectId: string;
  colorTextureId: string;
  /** `Private` storage, with the usages the scaler asks for (`ShaderWrite`, `RenderTarget`). */
  outputTextureId: string;
  depthTextureId?: string;
  /** Screen-space motion from the previous frame, in pixels after `motionScaleX/Y`. */
  motionTextureId?: string;
  /** `FrameInterpolator`: the previous color frame. */
  previousColorTextureId?: string;
  uiTextureId?: string;
  exposureTextureId?: string;
  reactiveMaskTextureId?: string;
  diffuseAlbedoTextureId?: string;
  specularAlbedoTextureId?: string;
  normalTextureId?: string;
  roughnessTextureId?: string;
  /** The rendered part of the input, for dynamic resolution. */
  inputContentWidth?: number;
  inputContentHeight?: number;
  /** Subpixel jitter of this frame, -0.5 to 0.5. */
  jitterX?: number;
  jitterY?: number;
  motionScaleX?: number;
  motionScaleY?: number;
  preExposure?: number;
  /** Nearer is larger. Defaults to false. */
  depthReversed?: boolean;
  /** Discard the history: first frame, camera cut. */
  reset?: boolean;
  /** `FrameInterpolator`: seconds between the two frames, and the camera. */
  deltaTime?: number;
  nearPlane?: number;
  farPlane?: number;
  /** Degrees. */
  fieldOfView?: number;
  aspectRatio?: number;
  /** `TemporalDenoisedScaler`: 16 numbers, column-major. */
  worldToViewMatrix?: number[];
  viewToClipMatrix?: number[];
};

// Metal 4

export type TensorDataType =
  | "Float32"
  | "Float16"
  | "BFloat16"
  | "Int8"
  | "UInt8"
  | "Int16"
  | "UInt16"
  | "Int32"
  | "UInt32"
  /** iOS 26.4. */
  | "Int4"
  | "UInt4";

export type TensorUsage = "Compute" | "Render" | "MachineLearning";

export type TensorDescriptor = {
  /** Sizes, innermost (fastest-varying) dimension first. */
  dimensions: number[];
  /** Defaults to `Float32`. */
  dataType?: TensorDataType;
  /** Defaults to `Compute`. */
  usage?: TensorUsage | TensorUsage[];
  /** Initial contents, tightly packed. */
  data?: BinaryData;
  /** Use an existing buffer's memory. */
  bufferId?: string;
  bufferOffset?: number;
  /** Element strides, with `bufferId`. */
  strides?: number[];
};

export type Tensor = {
  id: string;
  dimensions: number[];
  dataType: TensorDataType;
  /** Size of the tightly packed contents. */
  byteLength: number;
};

export type TensorSlice = { origin?: number[]; dimensions?: number[] };

export type MachineLearningPipelineDescriptor = {
  /** A library loaded from an `.mtlpackage` with `loadShaderLibrary`. */
  libraryId: string;
  functionName: string;
  /** Dimensions of inputs with flexible sizes, by buffer index. */
  inputDimensions?: Record<number, number[]>;
};

export type MachineLearningPipelineState = {
  id: string;
  intermediatesHeapSize: number;
  bindings: { name: string; index: number; dimensions?: number[] }[];
};

/**
 * A step on the Metal 4 queue. `buffers` also takes tensor ids, bound at `[[buffer(i)]]` as
 * `tensor<...>`. Give a `machineLearningPipelineId`, or a `pipelineId` with `threads` or
 * `threadgroups`.
 */
export type Metal4Step = ResourceBindings & {
  pipelineId?: string;
  machineLearningPipelineId?: string;
  threads?: ThreadSize;
  threadgroups?: ThreadSize;
  threadsPerThreadgroup?: ThreadSize;
  threadgroupMemoryLengths?: number[];
  repeatCount?: number;
};

// Metal Performance Shaders

/** Per-channel values: red, green, blue, alpha. */
export type ImageStatistics = {
  min: number[];
  max: number[];
  mean: number[];
  variance: number[];
};

export type HistogramOptions = {
  /** A power of two, at least 256 (the default). */
  entries?: number;
  /** Pixel value of the first bin. Defaults to 0. */
  minValue?: number;
  /** Pixel value of the last bin. Defaults to 1. */
  maxValue?: number;
};

/** Pixel counts per bin. Channels the format lacks are empty or zero. */
export type ImageHistogram = {
  red: number[];
  green: number[];
  blue: number[];
  alpha: number[];
};

/** `result = alpha * left * right + beta * result`. Buffers hold packed, row-major Float32. */
export type MatrixMultiplication = {
  leftBufferId: string;
  rightBufferId: string;
  resultBufferId: string;
  /** Rows of the result. */
  rows: number;
  /** Columns of the result. */
  columns: number;
  /** Columns of the left matrix = rows of the right one (after transposing). */
  innerDimension: number;
  transposeLeft?: boolean;
  transposeRight?: boolean;
  /** Defaults to 1. */
  alpha?: number;
  /** Defaults to 0. */
  beta?: number;
};

/** `matrix * solution = rightHandSide` by LU decomposition. Packed, row-major Float32. */
export type LinearSystem = {
  matrixBufferId: string;
  rightHandSideBufferId: string;
  solutionBufferId: string;
  /** Rows (and columns) of the matrix. */
  order: number;
  /** Columns of the right-hand side and the solution. Defaults to 1. */
  rightHandSideCount?: number;
};

export type FourierTransform = {
  /** Float32; complex values are interleaved (re, im). */
  inputBufferId: string;
  outputBufferId: string;
  /** One to three sizes, slowest-varying first: `[n]`, `[rows, columns]`. */
  shape: number[];
  /** Transforms stored one after the other. Defaults to 1. */
  batchCount?: number;
  /**
   * `RealToHermitean` writes only the `n / 2 + 1` non-redundant values of the last dimension, and
   * `HermiteanToReal` reads them. Defaults to `ComplexToComplex`.
   */
  transform?: "ComplexToComplex" | "RealToHermitean" | "HermiteanToReal";
  /** Defaults to true for `HermiteanToReal`, else false. */
  inverse?: boolean;
  /** Defaults to `Size` for inverse transforms and `None` otherwise. */
  scaling?: "None" | "Size" | "Unitary";
};

export type GPUTimes = { gpuTimeMs: number | null; cpuTimeMs: number };
