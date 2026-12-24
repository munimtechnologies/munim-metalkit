import type {
  MaterialDescriptor,
  MunimMetalkitViewProps,
  SceneDescriptor,
} from "./MunimMetalkit.types";
import type { MetalViewProps } from "./specs/MunimMetalkitView.nitro";

/** View props that are forwarded to the native view (everything except events, refs and style). */
export type ForwardedViewProps = Omit<
  MetalViewProps,
  | "onLoad"
  | "onRender"
  | "onError"
  | "onAnimationComplete"
  | "hybridRef"
  | "style"
>;

/** Public prop names handled by `toNativeViewProps`. */
export const VIEW_PROP_NAMES: ReadonlySet<string> = new Set([
  "drawableSize",
  "clearColor",
  "computeThreads",
  "preferredFramesPerSecond",
  "enableSetNeedsDisplay",
  "paused",
  "autoResizeDrawable",
  "colorPixelFormat",
  "depthStencilPixelFormat",
  "sampleCount",
  "renderPipelineId",
  "vertexCount",
  "instanceCount",
  "primitiveType",
  "computePipelineId",
  "buffers",
  "textures",
  "uniformBufferId",
  "renderScale",
  "indexBufferId",
  "indexType",
  "indexCount",
  "cullMode",
  "frontFacingWinding",
  "samplers",
  "scene",
  "camera",
  "lighting",
]);

const TEXTURE_KEYS = [
  "diffuseTexture",
  "normalTexture",
  "specularTexture",
  "emissiveTexture",
  "metallicTexture",
  "roughnessTexture",
  "occlusionTexture",
] as const;

/** Keeps the ids of the meshes, textures and animations, not everything known about them. */
function sceneJson(scene: SceneDescriptor): string {
  const material = (item: MaterialDescriptor) => {
    const result: MaterialDescriptor = { ...item };
    for (const key of TEXTURE_KEYS) {
      const texture = item[key];
      if (texture) result[key] = { id: texture.id };
    }
    return result;
  };
  return JSON.stringify({
    ...scene,
    textures: undefined,
    meshes: scene.meshes.map(({ id, transform, materialIndex }) => ({
      id,
      transform,
      materialIndex,
    })),
    materials: scene.materials?.map(material),
    animations: scene.animations?.map(({ id }) => ({ id })),
  });
}

/**
 * Converts the public props to the native (Nitro) props: structured sizes and colors become
 * arrays, and the scene props become JSON. Only props that are set are included, so a removed prop reaches native code as
 * "unset" and restores its default.
 */
export function toNativeViewProps(
  props: MunimMetalkitViewProps,
): ForwardedViewProps {
  const {
    drawableSize,
    clearColor,
    computeThreads,
    preferredFramesPerSecond,
    enableSetNeedsDisplay,
    paused,
    autoResizeDrawable,
    colorPixelFormat,
    depthStencilPixelFormat,
    sampleCount,
    renderPipelineId,
    vertexCount,
    instanceCount,
    primitiveType,
    computePipelineId,
    buffers,
    textures,
    uniformBufferId,
    renderScale,
    indexBufferId,
    indexType,
    indexCount,
    cullMode,
    frontFacingWinding,
    samplers,
    scene,
    camera,
    lighting,
  } = props;
  return {
    preferredFramesPerSecond,
    enableSetNeedsDisplay,
    paused,
    autoResizeDrawable,
    colorPixelFormat,
    depthStencilPixelFormat,
    sampleCount,
    renderPipelineId,
    vertexCount,
    instanceCount,
    primitiveType,
    computePipelineId,
    buffers,
    textures,
    uniformBufferId,
    renderScale,
    indexBufferId,
    indexType,
    indexCount,
    cullMode,
    frontFacingWinding,
    samplers,
    // Sent as JSON: an unchanged scene is an equal string, so it is not applied again.
    scene: scene ? sceneJson(scene) : undefined,
    camera: camera ? JSON.stringify(camera) : undefined,
    lighting: lighting ? JSON.stringify(lighting) : undefined,
    drawableSize: drawableSize
      ? [drawableSize.width, drawableSize.height]
      : undefined,
    clearColor: clearColor
      ? [
          clearColor.red ?? 0,
          clearColor.green ?? 0,
          clearColor.blue ?? 0,
          clearColor.alpha ?? 1,
        ]
      : undefined,
    computeThreads: computeThreads
      ? [
          computeThreads.width,
          computeThreads.height ?? 1,
          computeThreads.depth ?? 1,
        ]
      : undefined,
  };
}
