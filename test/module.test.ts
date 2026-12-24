import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

import MunimMetalkit from "../src/MunimMetalkitModule";
import WebModule from "../src/MunimMetalkitModule.web";
import {
  ASYNC_METHOD_NAMES,
  INVOKE_BYTES_METHOD_NAMES,
  INVOKE_METHOD_NAMES,
} from "../src/methodNames";

// jest.mock calls are hoisted above the imports, so the fake HybridObject is created inside the
// factory and read back through jest.requireMock.
jest.mock("react-native", () => ({ Platform: { OS: "ios" } }));
jest.mock("react-native-nitro-modules", () => {
  const native = {
    isMetalAvailable: jest.fn(() => true),
    mapBuffer: jest.fn(),
    invoke: jest.fn(),
    invokeBytes: jest.fn(),
    getMetalCapabilities: jest.fn(),
    updateBuffer: jest.fn(),
  };
  return { NitroModules: { createHybridObject: () => native } };
});

const mockNative = jest
  .requireMock<{
    NitroModules: { createHybridObject: () => Record<string, jest.Mock> };
  }>("react-native-nitro-modules")
  .NitroModules.createHybridObject() as Record<
  | "isMetalAvailable"
  | "mapBuffer"
  | "invoke"
  | "invokeBytes"
  | "getMetalCapabilities"
  | "updateBuffer",
  jest.Mock
>;

describe("MunimMetalkit module", () => {
  beforeEach(() => jest.clearAllMocks());

  it("exposes every async method on native and web", () => {
    for (const name of ASYNC_METHOD_NAMES) {
      expect(
        typeof (MunimMetalkit as unknown as Record<string, unknown>)[name],
      ).toBe("function");
      expect(
        typeof (WebModule as unknown as Record<string, unknown>)[name],
      ).toBe("function");
    }
    expect(typeof MunimMetalkit.mapBuffer).toBe("function");
    expect(typeof WebModule.mapBuffer).toBe("function");
  });

  it("mapBuffer returns the native ArrayBuffer itself", () => {
    const memory = new ArrayBuffer(32);
    mockNative.mapBuffer.mockReturnValue(memory);
    expect(MunimMetalkit.mapBuffer("buf")).toBe(memory);
    expect(mockNative.mapBuffer).toHaveBeenCalledWith("buf");
  });

  it("mapBuffer throws coded errors synchronously", () => {
    mockNative.mapBuffer.mockImplementation(() => {
      throw new Error("[ERR_INVALID_ARGUMENT] mapBuffer: Private buffers ...");
    });
    expect(() => MunimMetalkit.mapBuffer("private")).toThrow(
      expect.objectContaining({ code: "ERR_INVALID_ARGUMENT" }),
    );
    expect(() => WebModule.mapBuffer("x")).toThrow(
      expect.objectContaining({ code: "ERR_METAL_UNAVAILABLE" }),
    );
  });

  it("sends descriptor-driven calls as JSON and parses the result", async () => {
    mockNative.invoke.mockResolvedValue(
      '{"gpuTimeMs":null,"cpuTimeMs":1.5,"dispatchCount":11}',
    );
    const steps = [
      { pipelineId: "a", buffers: ["x"], threads: { width: 100 } },
      { pipelineId: "b", threadgroups: { width: 2 }, repeatCount: 10 },
    ];
    await expect(MunimMetalkit.dispatchComputeBatch(steps)).resolves.toEqual({
      gpuTimeMs: null,
      cpuTimeMs: 1.5,
      dispatchCount: 11,
    });
    const [method, args, data] = mockNative.invoke.mock.calls[0];
    expect(method).toBe("dispatchComputeBatch");
    expect(JSON.parse(args)).toEqual([steps]);
    expect(data).toBeUndefined();
  });

  it("maps native errors of descriptor-driven calls to error codes", async () => {
    mockNative.invoke.mockRejectedValue(
      new Error("[ERR_UNSUPPORTED] Ray tracing is not supported."),
    );
    await expect(
      MunimMetalkit.createAccelerationStructure({ geometries: [] }),
    ).rejects.toMatchObject({ code: "ERR_UNSUPPORTED" });
  });

  it("resolves void methods with undefined", async () => {
    mockNative.invoke.mockResolvedValue("null");
    await expect(
      MunimMetalkit.setLayerOpacity("canvas", "layer", 0.5),
    ).resolves.toBeUndefined();
    expect(mockNative.invoke).toHaveBeenCalledWith(
      "setLayerOpacity",
      '["canvas","layer",0.5]',
      undefined,
    );
  });

  it("returns the bytes of invokeBytes methods", async () => {
    const bytes = new ArrayBuffer(4);
    mockNative.invokeBytes.mockResolvedValue(bytes);
    await expect(MunimMetalkit.exportCanvas2D("c", "png")).resolves.toBe(bytes);
  });

  it("wraps the one-pass shorthands in submitPasses", async () => {
    mockNative.invoke.mockResolvedValue("{}");
    await MunimMetalkit.blit([{ type: "generateMipmaps", destinationId: "t" }]);
    await MunimMetalkit.applyImageFilter(
      { filter: "Sobel", sourceTextureId: "a", destinationTextureId: "b" },
      { profile: true },
    );
    const calls = mockNative.invoke.mock.calls.map(([method, args]) => [
      method,
      JSON.parse(args),
    ]);
    expect(calls).toEqual([
      [
        "submitPasses",
        [
          [
            {
              type: "blit",
              operations: [{ type: "generateMipmaps", destinationId: "t" }],
            },
          ],
          null,
        ],
      ],
      [
        "submitPasses",
        [
          [
            {
              type: "imageFilter",
              filter: "Sobel",
              sourceTextureId: "a",
              destinationTextureId: "b",
            },
          ],
          { profile: true },
        ],
      ],
    ]);
  });

  it("sends an endless animation as repeatCount -1", async () => {
    mockNative.invoke.mockResolvedValue("{}");
    await MunimMetalkit.createAnimation({ duration: 1, repeatCount: Infinity });
    expect(JSON.parse(mockNative.invoke.mock.calls[0][1])).toEqual([
      { duration: 1, repeatCount: -1 },
    ]);
  });

  it("has a Swift handler for every descriptor-driven method, and no others", () => {
    const dir = join(__dirname, "../ios");
    const source = readdirSync(dir)
      .filter((name) => name.endsWith(".swift"))
      .map((name) => readFileSync(join(dir, name), "utf8"))
      .join("\n");
    const names = [
      ...source.matchAll(
        /^ {4}"(\w+)": (?:\.(?:work|ordered|main|async)|release\(|onCanvas)/gm,
      ),
    ].map((match) => match[1]);
    expect(names.sort()).toEqual(
      [...INVOKE_METHOD_NAMES, ...INVOKE_BYTES_METHOD_NAMES].sort(),
    );
  });

  it("reports the MetalFX and mesh-shader capabilities", async () => {
    mockNative.getMetalCapabilities.mockResolvedValue({
      osVersion: "27.0",
      compiledWithMetal4SDK: true,
      appleGPUFamily: 9,
      metal3: true,
      metal4: true,
      mtl4CommandQueue: true,
      mtl4Compiler: true,
      tensors: true,
      residencySets: true,
      raytracing: true,
      metalFXSpatial: true,
      metalFXTemporal: true,
      metalFXFrameInterpolation: false,
      meshShaders: true,
      nonUniformThreadgroups: true,
      metalFXDenoisedScaling: true,
      argumentBuffers: true,
      gpuTimestamps: true,
      performanceShaders: true,
      bcTextureCompression: false,
    });
    const caps = await MunimMetalkit.getMetalCapabilities();
    expect(caps).toMatchObject({
      metalFXSpatial: true,
      metalFXTemporal: true,
      metalFXFrameInterpolation: false,
      meshShaders: true,
      nonUniformThreadgroups: true,
      appleGPUFamily: 9,
      metalFXDenoisedScaling: true,
      argumentBuffers: true,
      gpuTimestamps: true,
      performanceShaders: true,
      bcTextureCompression: false,
    });
    expect(caps.unsupportedReason).toBeUndefined();
  });

  it("sends a sub-view's bytes, not its whole backing buffer", async () => {
    mockNative.updateBuffer.mockResolvedValue(undefined);
    const backing = new Float32Array([1, 2, 3, 4]);
    await MunimMetalkit.updateBuffer("buf", backing.subarray(1, 3), 8);
    const [, sent, offset] = mockNative.updateBuffer.mock.calls[0];
    expect(Array.from(new Float32Array(sent))).toEqual([2, 3]);
    expect(offset).toBe(8);
  });
});
