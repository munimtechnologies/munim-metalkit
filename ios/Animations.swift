import Foundation
import Metal
import QuartzCore

struct AnimationTargetRecord: Decodable {
  var bufferId: String
  /// Byte offset of the first Float32.
  var offset: Int?
  var from: [Float]
  var to: [Float]
}

struct AnimationRecord: Decodable {
  /// Seconds.
  var duration: Double
  /// Times to play. -1 repeats until stopped.
  var repeatCount: Double?
  var autoreverses: Bool?
  var timingFunction: String?
  var target: AnimationTargetRecord?
}

struct AnimationResult: Encodable {
  let id: String
  let duration: Double
  let repeatCount: Double
  let autoreverses: Bool
  let timingFunction: String
  let isRunning: Bool
  let currentTime: Double
  /// Eased progress, 0...1.
  let progress: Double
}

/// A clock with easing that writes interpolated floats into a Shared buffer. The view samples it for
/// every frame, so a shader animates without JavaScript running.
final class NativeAnimation: @unchecked Sendable {
  let id: String
  private let record: AnimationRecord
  private let curve: (Double, Double, Double, Double)
  private let buffer: MTLBuffer?
  private let lock = NSLock()
  private var elapsed = 0.0
  private var startedAt: CFTimeInterval?

  init(id: String, _ record: AnimationRecord) throws {
    guard record.duration > 0, record.duration.isFinite else {
      throw MetalKitError.invalidArgument("duration must be greater than 0 seconds.")
    }
    if let count = record.repeatCount, count <= 0, count != -1 {
      throw MetalKitError.invalidArgument("repeatCount must be greater than 0, or -1 to repeat forever.")
    }
    switch record.timingFunction {
    case nil, "Linear": curve = (0, 0, 1, 1)
    case "EaseIn": curve = (0.42, 0, 1, 1)
    case "EaseOut": curve = (0, 0, 0.58, 1)
    case "EaseInEaseOut": curve = (0.42, 0, 0.58, 1)
    case "Default": curve = (0.25, 0.1, 0.25, 1)
    case let other?: throw MetalKitError.invalidArgument("Unknown timingFunction '\(other)'.")
    }
    if let target = record.target {
      let buffer = try MetalStore.shared.buffers.get(target.bufferId)
      guard buffer.storageMode != .private else {
        throw MetalKitError.invalidArgument("An animation's buffer must use Shared storage.")
      }
      guard target.from.count == target.to.count, !target.from.isEmpty, (target.offset ?? 0) % 4 == 0 else {
        throw MetalKitError.invalidArgument("from and to need the same number of values, and offset must be a multiple of 4.")
      }
      try checkRange(target.offset ?? 0, target.from.count * 4, in: buffer.length, "Animation target")
      self.buffer = buffer
    } else {
      buffer = nil
    }
    self.id = id
    self.record = record
  }

  private var cycle: Double { record.duration * (record.autoreverses == true ? 2 : 1) }
  private var total: Double {
    let count = record.repeatCount ?? 1
    return count == -1 ? .infinity : cycle * count
  }

  private func time(at now: CFTimeInterval) -> Double {
    return min(elapsed + (startedAt.map { now - $0 } ?? 0), total)
  }

  private func progress(at time: Double) -> Double {
    var phase = time / record.duration
    if time >= total {
      // Ends on the last cycle's final value, not on the first value of the next one.
      let last = total / record.duration
      phase = record.autoreverses == true ? last.truncatingRemainder(dividingBy: 2) : last.truncatingRemainder(dividingBy: 1)
      if phase == 0 { phase = record.autoreverses == true ? 2 : 1 }
    } else {
      phase = phase.truncatingRemainder(dividingBy: record.autoreverses == true ? 2 : 1)
    }
    return ease(phase > 1 ? 2 - phase : phase)
  }

  /// y of the cubic Bezier timing curve at x.
  private func ease(_ x: Double) -> Double {
    if curve == (0, 0, 1, 1) || x <= 0 || x >= 1 { return min(max(x, 0), 1) }
    func bezier(_ a: Double, _ b: Double, _ t: Double) -> Double {
      let u = 1 - t
      return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }
    var (low, high) = (0.0, 1.0)
    for _ in 0..<30 {
      let middle = (low + high) / 2
      if bezier(curve.0, curve.2, middle) < x { low = middle } else { high = middle }
    }
    return bezier(curve.1, curve.3, (low + high) / 2)
  }

  private func write(_ progress: Double) {
    guard let target = record.target, let buffer else { return }
    let values = buffer.contents().advanced(by: target.offset ?? 0).assumingMemoryBound(to: Float.self)
    for index in target.from.indices {
      values[index] = target.from[index] + (target.to[index] - target.from[index]) * Float(progress)
    }
  }

  var isRunning: Bool { lock.withLock { startedAt != nil } }

  /// Continues, or starts over when the animation had finished.
  func start() {
    lock.withLock {
      if elapsed >= total { elapsed = 0 }
      if startedAt == nil { startedAt = CACurrentMediaTime() }
    }
    AnimationDriver.shared.wake()
  }

  func pause() {
    lock.withLock {
      elapsed = time(at: CACurrentMediaTime())
      startedAt = nil
    }
  }

  /// Back to the start. Returns whether it was running.
  func stop() -> Bool {
    return lock.withLock {
      defer {
        elapsed = 0
        startedAt = nil
        write(0)
      }
      return startedAt != nil
    }
  }

  func seek(_ time: Double) throws {
    guard time >= 0, time.isFinite else { throw MetalKitError.invalidArgument("time must be 0 or more seconds.") }
    lock.withLock {
      elapsed = min(time, total)
      if startedAt != nil { startedAt = CACurrentMediaTime() }
      write(progress(at: elapsed))
    }
  }

  /// Writes the current values. Returns true when this call finished the animation.
  func tick() -> Bool {
    return lock.withLock {
      guard startedAt != nil else { return false }
      let now = time(at: CACurrentMediaTime())
      write(progress(at: now))
      guard now >= total else { return false }
      elapsed = total
      startedAt = nil
      return true
    }
  }

  var result: AnimationResult {
    return lock.withLock {
      let now = time(at: CACurrentMediaTime())
      return AnimationResult(
        id: id, duration: record.duration, repeatCount: record.repeatCount ?? 1,
        autoreverses: record.autoreverses ?? false, timingFunction: record.timingFunction ?? "Linear",
        isRunning: startedAt != nil, currentTime: now, progress: progress(at: now))
    }
  }
}

/// Ticks running animations: from every view frame, and from a timer when no view is drawing.
final class AnimationDriver: @unchecked Sendable {
  static let shared = AnimationDriver()

  private let queue = DispatchQueue(label: "munim-metalkit.animations", qos: .userInteractive)
  private let lock = NSLock()
  private var timer: DispatchSourceTimer?

  func wake() {
    lock.withLock {
      guard timer == nil else { return }
      let timer = DispatchSource.makeTimerSource(queue: queue)
      timer.schedule(deadline: .now(), repeating: 1.0 / 120, leeway: .milliseconds(1))
      timer.setEventHandler { [weak self] in self?.tick() }
      self.timer = timer
      timer.resume()
    }
  }

  /// Called for every view frame.
  func tickIfRunning() {
    guard lock.withLock({ timer != nil }) else { return }
    tick()
  }

  func tick() {
    let animations = MetalStore.shared.animations.values
    var running = false
    for animation in animations {
      if animation.tick() {
        AnimationDriver.report(animation.id, completed: true)
      } else if animation.isRunning {
        running = true
      }
    }
    if !running {
      lock.withLock {
        // A start() between the loop and here has already set its state; keep ticking for it.
        guard !MetalStore.shared.animations.values.contains(where: \.isRunning) else { return }
        timer?.cancel()
        timer = nil
      }
    }
  }

  static func report(_ id: String, completed: Bool) {
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        MetalViewRegistry.views.forEach { $0.onAnimationComplete?(id, completed) }
      }
    }
  }
}

extension ExtendedAPI {
  private static func animation(_ args: InvokeArgs) throws -> NativeAnimation {
    return try MetalStore.shared.animations.get(try args.next(String.self))
  }

  static let animationHandlers: [String: Handler] = [
    // Ordered: start, seek and pause must apply in call order.
    "createAnimation": .ordered { args in
      let id = UUID().uuidString
      let animation = try NativeAnimation(id: id, try args.next())
      MetalStore.shared.animations.set(animation, id: id, owner: args.owner)
      return animation.result
    },
    "getAnimation": .ordered { args in try animation(args).result },
    "startAnimation": .ordered { args in
      try animation(args).start()
      return NoResult()
    },
    "pauseAnimation": .ordered { args in
      try animation(args).pause()
      return NoResult()
    },
    "stopAnimation": .ordered { args in
      let animation = try animation(args)
      if animation.stop() { AnimationDriver.report(animation.id, completed: false) }
      return NoResult()
    },
    "setAnimationTime": .ordered { args in
      try animation(args).seek(try args.next(Double.self))
      return NoResult()
    },
    "releaseAnimation": .ordered { args in
      MetalStore.shared.animations.remove(try args.next(String.self))
      return NoResult()
    },
  ]
}
