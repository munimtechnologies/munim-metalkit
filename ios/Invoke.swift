import Foundation
import Metal

/// The descriptor-driven part of the API.
///
/// Render passes, ray tracing, tensors, the 2D canvas and so on take nested descriptors with unions
/// and optional parts. The TypeScript wrapper sends them as JSON through `invoke` (binary values are
/// collected in one ArrayBuffer and referenced by `{ "$data": [offset, length] }`), and this file
/// decodes them into `Decodable` records. A missing or mistyped field rejects with
/// `ERR_INVALID_ARGUMENT` and the path of the field.
final class InvokeArgs {
  private struct Root: Decodable {
    let container: UnkeyedDecodingContainer
    init(from decoder: Decoder) throws {
      container = try decoder.unkeyedContainer()
    }
  }

  static let dataKey = CodingUserInfoKey(rawValue: "munim.data")!

  private var container: UnkeyedDecodingContainer
  /// The module instance that made the call; resources it creates are tagged with it.
  let owner: ObjectIdentifier

  init(json: String, data: Data?, owner: ObjectIdentifier) throws {
    let decoder = JSONDecoder()
    decoder.userInfo[InvokeArgs.dataKey] = data ?? Data()
    do {
      container = try decoder.decode(Root.self, from: Data(json.utf8)).container
    } catch {
      throw InvokeArgs.describe(error)
    }
    self.owner = owner
  }

  func next<T: Decodable>(_ type: T.Type = T.self) throws -> T {
    do {
      return try container.decode(type)
    } catch {
      throw InvokeArgs.describe(error)
    }
  }

  func optional<T: Decodable>(_ type: T.Type = T.self) throws -> T? {
    if container.isAtEnd { return nil }
    do {
      return try container.decodeIfPresent(type)
    } catch {
      throw InvokeArgs.describe(error)
    }
  }

  private static func describe(_ error: Error) -> MetalKitException {
    guard let error = error as? DecodingError else { return MetalKitError.wrap(error) }
    func path(_ context: DecodingError.Context) -> String {
      let text = context.codingPath.enumerated().map { index, key -> String in
        if index == 0, let position = key.intValue { return "argument \(position + 1)" }
        if let position = key.intValue { return "[\(position)]" }
        return ".\(key.stringValue)"
      }.joined()
      return text.isEmpty ? "arguments" : text
    }
    switch error {
    case .keyNotFound(let key, let context):
      return MetalKitError.invalidArgument("\(path(context)).\(key.stringValue) is required.")
    case .typeMismatch(let type, let context):
      return MetalKitError.invalidArgument("\(path(context)) must be of type \(type).")
    case .valueNotFound(let type, let context):
      return MetalKitError.invalidArgument("\(path(context)) must be of type \(type), got nothing.")
    case .dataCorrupted(let context):
      return MetalKitError.invalidArgument("\(path(context)): \(context.debugDescription)")
    @unknown default:
      return MetalKitError.invalidArgument(error.localizedDescription)
    }
  }
}

/// Bytes that travelled next to the JSON.
struct BinaryArg: Decodable {
  let data: Data

  private enum CodingKeys: String, CodingKey { case reference = "$data" }

  init(from decoder: Decoder) throws {
    let range = try decoder.container(keyedBy: CodingKeys.self).decode([Int].self, forKey: .reference)
    guard let all = decoder.userInfo[InvokeArgs.dataKey] as? Data, range.count == 2,
      range[0] >= 0, range[1] >= 0, range[0] + range[1] <= all.count
    else {
      throw DecodingError.dataCorrupted(
        .init(codingPath: decoder.codingPath, debugDescription: "invalid binary reference"))
    }
    let start = all.startIndex + range[0]
    data = all.subdata(in: start..<(start + range[1]))
  }
}

/// `null` for JavaScript.
struct NoResult: Encodable {
  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encodeNil()
  }
}

/// Encodes nil as `null` instead of leaving the key out.
struct Nullable<Value: Encodable>: Encodable {
  let value: Value?
  init(_ value: Value?) { self.value = value }
  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    if let value { try container.encode(value) } else { try container.encodeNil() }
  }
}

/// `"A"` or `["A", "B"]`.
struct StringList: Decodable {
  let values: [String]
  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let one = try? container.decode(String.self) {
      values = [one]
    } else {
      values = try container.decode([String].self)
    }
  }
}

typealias InvokeReply = (Result<any Encodable, Error>) -> Void

/// Method table behind `invoke` and `invokeBytes`.
enum ExtendedAPI {
  enum Handler: @unchecked Sendable {
    /// Runs on the module's concurrent work queue.
    case work((InvokeArgs) throws -> any Encodable)
    /// Runs on a serial queue, in call order (2D canvas: drawing order matters).
    case ordered((InvokeArgs) throws -> any Encodable)
    /// Runs on the main thread (views).
    case main(@MainActor (InvokeArgs) throws -> any Encodable)
    /// Starts GPU work and replies from its completion handler.
    case async((InvokeArgs, @escaping InvokeReply) throws -> Void)
  }

  enum BytesHandler: @unchecked Sendable {
    case work((InvokeArgs) throws -> Data)
    case ordered((InvokeArgs) throws -> Data)
  }

  static let orderedQueue = DispatchQueue(label: "munim-metalkit.canvas", qos: .userInitiated)

  static let handlers: [String: Handler] = {
    var all: [String: Handler] = [:]
    let groups: [[String: Handler]] = [
      resourceHandlers, pipelineHandlers, passHandlers, rayTracingHandlers, effectHandlers,
      metal4Handlers, performanceShaderHandlers, canvasHandlers, meshHandlers, sceneHandlers,
      animationHandlers,
    ]
    for group in groups {
      all.merge(group) { _, new in new }
    }
    return all
  }()

  static let bytesHandlers: [String: BytesHandler] =
    canvasBytesHandlers.merging(metal4BytesHandlers) { _, new in new }

  static func invoke(method: String, json: String, data: Data?, owner: ObjectIdentifier, reply: @escaping InvokeReply) {
    guard let handler = handlers[method] else {
      reply(.failure(MetalKitError.invalidArgument("Unknown native method '\(method)'.")))
      return
    }
    func run(_ body: () throws -> any Encodable) {
      do { reply(.success(try body())) } catch { reply(.failure(error)) }
    }
    switch handler {
    case .work(let body):
      metalWorkQueue.async { run { try body(InvokeArgs(json: json, data: data, owner: owner)) } }
    case .ordered(let body):
      orderedQueue.async { run { try body(InvokeArgs(json: json, data: data, owner: owner)) } }
    case .main(let body):
      DispatchQueue.main.async {
        MainActor.assumeIsolated { run { try body(InvokeArgs(json: json, data: data, owner: owner)) } }
      }
    case .async(let body):
      metalWorkQueue.async {
        do {
          try body(InvokeArgs(json: json, data: data, owner: owner), reply)
        } catch {
          reply(.failure(error))
        }
      }
    }
  }

  static func invokeBytes(
    method: String, json: String, data: Data?, owner: ObjectIdentifier, reply: @escaping (Result<Data, Error>) -> Void
  ) {
    guard let handler = bytesHandlers[method] else {
      reply(.failure(MetalKitError.invalidArgument("Unknown native method '\(method)'.")))
      return
    }
    let (queue, body): (DispatchQueue, (InvokeArgs) throws -> Data)
    switch handler {
    case .work(let work): (queue, body) = (metalWorkQueue, work)
    case .ordered(let work): (queue, body) = (orderedQueue, work)
    }
    queue.async {
      do {
        reply(.success(try body(InvokeArgs(json: json, data: data, owner: owner))))
      } catch {
        reply(.failure(error))
      }
    }
  }

  static func encode(_ value: any Encodable) throws -> String {
    return String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
  }
}

// MARK: - Small shared records

extension SizeRecord: Decodable {
  private enum CodingKeys: String, CodingKey { case width, height, depth }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 1
    height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 1
    depth = try container.decodeIfPresent(Int.self, forKey: .depth) ?? 1
  }

  /// The size, after checking that every dimension is positive.
  func checked(_ name: String) throws -> MTLSize {
    guard width > 0, height > 0, depth > 0 else {
      throw MetalKitError.invalidArgument("\(name) dimensions must be greater than 0.")
    }
    return mtlSize
  }
}

struct OriginRecord: Decodable {
  var x: Int?
  var y: Int?
  var z: Int?
  var mtl: MTLOrigin { MTLOrigin(x: x ?? 0, y: y ?? 0, z: z ?? 0) }
}

struct ColorRecord: Decodable {
  var red: Double?
  var green: Double?
  var blue: Double?
  var alpha: Double?
  var mtl: MTLClearColor { MTLClearColor(red: red ?? 0, green: green ?? 0, blue: blue ?? 0, alpha: alpha ?? 1) }
  var simd: SIMD4<Float> { SIMD4(Float(red ?? 0), Float(green ?? 0), Float(blue ?? 0), Float(alpha ?? 1)) }
}

/// Throws unless `offset..<offset + count` lies inside `length` bytes.
func checkRange(_ offset: Int, _ count: Int, in length: Int, _ what: String) throws {
  guard offset >= 0, count >= 0, offset <= length, count <= length - offset else {
    throw MetalKitError.invalidArgument("\(what): \(count) bytes at offset \(offset) are outside the \(length)-byte buffer.")
  }
}
