import { packArgs } from "../src/invoke";

const bytes = (data: ArrayBuffer | undefined, range: [number, number]) =>
  Array.from(new Uint8Array(data!, range[0], range[1]));

describe("packArgs", () => {
  it("sends plain arguments without a buffer", () => {
    expect(packArgs(["id", undefined, { a: 1, b: undefined }])).toEqual({
      json: '["id",null,{"a":1}]',
      data: undefined,
    });
  });

  it("passes a single whole buffer without copying it", () => {
    const values = new Float32Array(new ArrayBuffer(8));
    const { json, data } = packArgs(["t", values]);
    expect(data).toBe(values.buffer);
    expect(JSON.parse(json)).toEqual(["t", { $data: [0, 8] }]);
  });

  it("collects nested binary values at aligned offsets", () => {
    const backing = new Uint8Array([9, 1, 2, 3, 9]);
    const second = new Uint8Array([4, 5]);
    const { json, data } = packArgs([
      [{ uniforms: backing.subarray(1, 4) }, { uniforms: second }],
    ]);
    const [[first, other]] = JSON.parse(json);
    expect(first.uniforms.$data).toEqual([0, 3]);
    expect(other.uniforms.$data).toEqual([16, 2]);
    expect(bytes(data, first.uniforms.$data)).toEqual([1, 2, 3]);
    expect(bytes(data, other.uniforms.$data)).toEqual([4, 5]);
  });

  it("sends a value that is used twice once", () => {
    const shared = new Uint8Array(new ArrayBuffer(4));
    const { json, data } = packArgs([{ a: shared, b: shared }]);
    expect(JSON.parse(json)).toEqual([
      { a: { $data: [0, 4] }, b: { $data: [0, 4] } },
    ]);
    expect(data).toBe(shared.buffer);
  });

  it("keeps empty buffers", () => {
    const { json, data } = packArgs([new Uint8Array(0)]);
    expect(JSON.parse(json)).toEqual([{ $data: [0, 0] }]);
    expect(data?.byteLength).toBe(0);
  });
});
