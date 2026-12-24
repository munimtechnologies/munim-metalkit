import { toNativeViewProps, VIEW_PROP_NAMES } from "../src/viewProps";

describe("toNativeViewProps", () => {
  it("converts structured props to arrays with defaults", () => {
    const native = toNativeViewProps({
      drawableSize: { width: 640, height: 480 },
      clearColor: { red: 0.5, green: 0.25, blue: 0.125, alpha: 1 },
      computeThreads: { width: 1024 },
    });
    expect(native.drawableSize).toEqual([640, 480]);
    expect(native.clearColor).toEqual([0.5, 0.25, 0.125, 1]);
    expect(native.computeThreads).toEqual([1024, 1, 1]);
  });

  it("forwards the custom-rendering props unchanged", () => {
    const native = toNativeViewProps({
      renderPipelineId: "render",
      computePipelineId: "compute",
      buffers: ["a", "b"],
      textures: ["t"],
      uniformBufferId: "u",
      vertexCount: 6,
      instanceCount: 100,
      primitiveType: "TriangleStrip",
      renderScale: 0.5,
      preferredFramesPerSecond: 0,
    });
    expect(native).toMatchObject({
      renderPipelineId: "render",
      computePipelineId: "compute",
      buffers: ["a", "b"],
      textures: ["t"],
      uniformBufferId: "u",
      vertexCount: 6,
      instanceCount: 100,
      primitiveType: "TriangleStrip",
      renderScale: 0.5,
      preferredFramesPerSecond: 0,
    });
  });

  it("leaves unset props undefined so native code restores defaults", () => {
    const native = toNativeViewProps({});
    for (const value of Object.values(native)) {
      expect(value).toBeUndefined();
    }
  });

  it("sends scenes as JSON with ids only", () => {
    const texture = { id: "t", width: 4 };
    const native = toNativeViewProps({
      scene: {
        meshes: [{ id: "m", vertexCount: 3, materialIndex: 0 } as never],
        materials: [{ shininess: 8, diffuseTexture: texture }],
      },
      camera: { position: { x: 0, y: 0, z: 5 } },
      lighting: { ambientColor: { red: 1, green: 1, blue: 1 } },
      indexBufferId: "i",
      samplers: ["s"],
    });
    expect(JSON.parse(native.scene!)).toEqual({
      meshes: [{ id: "m", materialIndex: 0 }],
      materials: [{ shininess: 8, diffuseTexture: { id: "t" } }],
    });
    expect(JSON.parse(native.camera!).position.z).toBe(5);
    expect(JSON.parse(native.lighting!).ambientColor.red).toBe(1);
    expect(native).toMatchObject({ indexBufferId: "i", samplers: ["s"] });
  });

  it("lists every converted prop in VIEW_PROP_NAMES", () => {
    expect(new Set(Object.keys(toNativeViewProps({})))).toEqual(
      new Set(VIEW_PROP_NAMES),
    );
  });
});
