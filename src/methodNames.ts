/** Async methods with their own native method (src/specs/MunimMetalkit.nitro.ts). */
const TYPED_METHOD_NAMES = [
  "getDeviceInfo",
  "getMetalCapabilities",
  "updateTexture",
  "readTexture",
  "generateMipmaps",
  "releaseTexture",
  "createBufferWithData",
  "updateBuffer",
  "getBufferContents",
  "releaseBuffer",
  "getShaderLibraryFunctionNames",
  "releaseShaderLibrary",
  "releaseComputePipelineState",
  "dispatchCompute",
  "releaseRenderPipelineState",
  "startRendering",
  "stopRendering",
  "pauseRendering",
  "resumeRendering",
  "setNeedsDisplay",
  "setPreferredFramesPerSecond",
  "setClearColor",
  "setDrawableSize",
  "takeScreenshot",
  "getPerformanceInfo",
] as const;

/**
 * Descriptor-driven methods: the public arguments go to the native `invoke` as they are, so each
 * name must have a handler in the `...Handlers` tables of the Swift sources.
 */
export const INVOKE_METHOD_NAMES = [
  // Resources
  "createTexture",
  "createTextureView",
  "loadTextureFromURL",
  "loadTextureFromData",
  "exportTexture",
  "createBuffer",
  "createSamplerState",
  "releaseSamplerState",
  "createDepthStencilState",
  "releaseDepthStencilState",
  "createHeap",
  "getHeapInfo",
  "releaseHeap",
  "createArgumentBuffer",
  "createSharedEvent",
  "getSharedEventValue",
  "signalSharedEvent",
  "waitForSharedEvent",
  "releaseSharedEvent",
  // Shaders and pipelines
  "createShaderLibrary",
  "createShaderLibraryFromData",
  "loadShaderLibrary",
  "getFunctionConstants",
  "createComputePipelineState",
  "createRenderPipelineState",
  "createBinaryArchive",
  "serializeBinaryArchive",
  "releaseBinaryArchive",
  // GPU work
  "submitPasses",
  "dispatchComputeBatch",
  "createIndirectCommandBuffer",
  "releaseIndirectCommandBuffer",
  // Ray tracing
  "createAccelerationStructure",
  "refitAccelerationStructure",
  "releaseAccelerationStructure",
  // MetalFX
  "createMetalFXEffect",
  "releaseMetalFXEffect",
  // Metal 4
  "createTensor",
  "updateTensor",
  "releaseTensor",
  "createMachineLearningPipelineState",
  "releaseMachineLearningPipelineState",
  "dispatchMetal4",
  // Metal Performance Shaders
  "getImageStatistics",
  "getImageHistogram",
  "multiplyMatrices",
  "solveLinearSystem",
  "fourierTransform",
  // Meshes
  "createMesh",
  "loadMeshFromURL",
  "loadMeshFromData",
  "updateMesh",
  "releaseMesh",
  // Animations
  "createAnimation",
  "getAnimation",
  "startAnimation",
  "pauseAnimation",
  "stopAnimation",
  "setAnimationTime",
  "releaseAnimation",
  // Scenes
  "setScene",
  "updateCamera",
  "updateLighting",
  "renderScene",
  // 2D canvas
  "createCanvas2D",
  "releaseCanvas2D",
  "clearCanvas2D",
  "drawLine2D",
  "drawRectangle2D",
  "drawCircle2D",
  "drawEllipse2D",
  "drawPath2D",
  "drawText2D",
  "measureText2D",
  "drawImage2D",
  "compositeCanvas2D",
  "saveCanvas2D",
  "restoreCanvas2D",
  "translateCanvas2D",
  "rotateCanvas2D",
  "scaleCanvas2D",
  "setTransformCanvas2D",
  "createDrawingLayer",
  "getDrawingLayers",
  "deleteDrawingLayer",
  "setActiveLayer",
  "setLayerOpacity",
  "setLayerBlendMode",
  "toggleLayerVisibility",
  "setBrushStyle",
  "setLineStyle",
  "setFillStyle",
  "setTextStyle",
  "resizeCanvas2D",
  "cropCanvas2D",
  "flipCanvas2D",
  "importImageToCanvas2D",
  "getCanvas2DPixel",
  "setCanvas2DPixel",
  "setCanvas2DData",
] as const;

/** Descriptor-driven methods that resolve with an ArrayBuffer. */
export const INVOKE_BYTES_METHOD_NAMES = [
  "readTensor",
  "exportCanvas2D",
  "getCanvas2DData",
] as const;

/** Shorthands for `submitPasses` with one pass, written in TypeScript. */
const SHORTHAND_METHOD_NAMES = [
  "renderPass",
  "blit",
  "applyImageFilter",
  "applyMetalFXEffect",
] as const;

// Every async method of the module (keep in sync with MunimMetalkitModule.ts).
export const ASYNC_METHOD_NAMES = [
  ...TYPED_METHOD_NAMES,
  ...INVOKE_METHOD_NAMES,
  ...INVOKE_BYTES_METHOD_NAMES,
  ...SHORTHAND_METHOD_NAMES,
] as const;
