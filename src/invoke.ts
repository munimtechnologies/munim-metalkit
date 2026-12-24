import type { MunimMetalkit as MunimMetalkitSpec } from "./specs/MunimMetalkit.nitro";

/** Alignment of each binary argument inside the combined buffer. */
const ALIGNMENT = 16;

function bytesOf(value: unknown): Uint8Array | undefined {
  if (value instanceof ArrayBuffer) return new Uint8Array(value);
  if (ArrayBuffer.isView(value)) {
    return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
  }
  return undefined;
}

/**
 * Turns the arguments of a descriptor-driven method into what native code decodes: a JSON array,
 * plus one ArrayBuffer holding every ArrayBuffer / typed array found anywhere in the arguments,
 * each replaced by `{ "$data": [byteOffset, byteLength] }`. A single whole ArrayBuffer is passed on
 * without a copy.
 */
export function packArgs(args: readonly unknown[]): {
  json: string;
  data: ArrayBuffer | undefined;
} {
  const chunks: Uint8Array[] = [];
  const offsets = new Map<unknown, number>();
  let length = 0;
  const json = JSON.stringify(args, (_key, value: unknown) => {
    const bytes = bytesOf(value);
    if (!bytes) return value;
    let offset = offsets.get(value);
    if (offset === undefined) {
      offset = length;
      offsets.set(value, offset);
      chunks.push(bytes);
      length = Math.ceil((offset + bytes.byteLength) / ALIGNMENT) * ALIGNMENT;
    }
    return { $data: [offset, bytes.byteLength] };
  });
  if (chunks.length === 0) return { json, data: undefined };
  const first = chunks[0]!;
  if (
    chunks.length === 1 &&
    first.buffer instanceof ArrayBuffer &&
    first.byteLength === first.buffer.byteLength
  ) {
    return { json, data: first.buffer };
  }
  const data = new Uint8Array(length);
  let offset = 0;
  for (const chunk of chunks) {
    data.set(chunk, offset);
    offset = Math.ceil((offset + chunk.byteLength) / ALIGNMENT) * ALIGNMENT;
  }
  return { json, data: data.buffer };
}

/** Calls a descriptor-driven native method and parses its JSON result (`null` becomes undefined). */
export async function invoke<T>(
  native: MunimMetalkitSpec,
  method: string,
  args: readonly unknown[],
): Promise<T> {
  const { json, data } = packArgs(args);
  const result: unknown = JSON.parse(await native.invoke(method, json, data));
  return (result === null ? undefined : result) as T;
}

/** Same, for methods that resolve with raw bytes. */
export function invokeBytes(
  native: MunimMetalkitSpec,
  method: string,
  args: readonly unknown[],
): Promise<ArrayBuffer> {
  const { json, data } = packArgs(args);
  return native.invokeBytes(method, json, data);
}
