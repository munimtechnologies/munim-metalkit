## [3.2.0](https://github.com/munimtechnologies/munim-metalkit/compare/v3.1.0...v3.2.0) (2026-12-24)

### ✨ Features

* render passes, ray tracing, MetalFX effects, Metal 4, Performance Shaders, scenes, animations and the 2D canvas ([#6](https://github.com/munimtechnologies/munim-metalkit/issues/6)) ([82c474b](https://github.com/munimtechnologies/munim-metalkit/commit/82c474bdfb6d5ee3f7ebe916f6e446b14b1aa131))

### 📚 Documentation

* Munim Technologies star-repo image instead of Expo's ([6e1fa3e](https://github.com/munimtechnologies/munim-metalkit/commit/6e1fa3e23936d3283be2ce969454c57bf3954444))

## [3.1.0](https://github.com/munimtechnologies/munim-metalkit/compare/v3.0.0...v3.1.0) (2026-11-16)

### ✨ Features

* custom shaders in the view, mapBuffer, compute batches and MetalFX upscaling ([f5b9a80](https://github.com/munimtechnologies/munim-metalkit/commit/f5b9a8050d07b030530cec45dc35efaa3076397b)), references [#5](https://github.com/munimtechnologies/munim-metalkit/issues/5)

### 🐛 Bug Fixes

* **ios:** explicit MTLTextureUsage for the scaled render target ([60a0561](https://github.com/munimtechnologies/munim-metalkit/commit/60a05618d55c0f32387c75a302db6fe6d20ffc8e))

### 💨 Performance Improvements

* **ios:** do not retry a MetalFX scaler configuration that failed, every frame ([cff3611](https://github.com/munimtechnologies/munim-metalkit/commit/cff3611e21983a431003c391123d4bf31b656a10))

### 📚 Documentation

* custom shaders in the view, mapBuffer, compute batches, MetalFX, library comparison ([831495f](https://github.com/munimtechnologies/munim-metalkit/commit/831495f0b714a5c20e1b20075f6bb52301a97253))
* fix the 3.0.0 changelog entry ([7d63ed8](https://github.com/munimtechnologies/munim-metalkit/commit/7d63ed81a3bb7b8bd62400138b4f4ffdf34beedc))

### 🛠️ Other changes

* **deps:** React Native 0.88.1, Nitro 0.37.2, Expo SDK 58.0.25, ESLint 10, semantic-release 26 ([13ba48e](https://github.com/munimtechnologies/munim-metalkit/commit/13ba48e613e3f5f76f42b8b8bd54331c47c047ff))
* lint the whole example app ([bafd992](https://github.com/munimtechnologies/munim-metalkit/commit/bafd992ade851c4e927c587019cb485b6c93ec7a))
* prettier on the example, lockfile peer range ([fd07d4e](https://github.com/munimtechnologies/munim-metalkit/commit/fd07d4ee2ff70a9503bdb6c4bdbdbcefcba4a42d))
* regenerate nitrogen 0.37.2 output and lockfile, apply prettier ([744febd](https://github.com/munimtechnologies/munim-metalkit/commit/744febd466b965b73ca5c3689dca258aa2d5a116))

# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [3.0.0] - 2026-10-16

### Changed

- **Breaking:** munim-metalkit is now a Nitro module (`react-native-nitro-modules` >= 0.37.1, a new peer dependency) instead of an Expo module, like the other munim packages. `expo-modules-core` is no longer required. Expo apps keep working through prebuild autolinking with no config plugin, and bare React Native apps can now use the package too. See "Upgrading from 2.x" in the README.
- The JavaScript API is unchanged: the same exports, types, Promise and sync split, error codes and messages, view props, `{ nativeEvent }` events and the `takeScreenshot()` / `renderFrame()` ref. The MTKView is a Nitro HybridView.
- The default export no longer extends Expo's `NativeModule`. It never emitted events; `addListener`, `removeListener`, `removeAllListeners`, `emit` and `listenerCount` remain as no-ops.
- Android keeps reporting Metal as unavailable. The view ref's `takeScreenshot()` and `renderFrame()` now exist there and reject with `ERR_METAL_UNAVAILABLE`.
- Example app on Expo SDK 58 and React Native 0.88.
- Nitro 0.37 does not build for iOS on React Native 0.83 and older with static CocoaPods (margelo/nitro#1573); stay on 2.x there.

Self-test, Release builds: iPad Air M3 (iPadOS 27.0.1) 17/17, the same as 2.1.0; Galaxy A14 (Android 15) 4/4.

## [2.1.0] - 2026-10-03

### Added

- `getMetalCapabilities()` reports Metal 4 support: `supportsFamily(.metal4)`, whether an
  `MTL4CommandQueue`, an `MTL4Compiler` and an `MTLTensor` can actually be created, residency set
  support, ray tracing, the highest Apple GPU family and the OS version. Missing features are
  reported as `false` with an `unsupportedReason`; Android and web reject with `ERR_METAL_UNAVAILABLE`.
  The Metal 4 probes are compiled behind `#if compiler(>=6.2)` and `#available(iOS 26, *)`, so
  the module still builds with Xcode 16 and runs on iOS 16.4.
- `getDeviceInfo().gpuFamilies` also lists `apple10` and `apple11`.
- Example self-test: capability-report consistency and GPU-family checks.

### Changed

- Example and dev dependencies on Expo SDK 57.0.26 (expo-modules-core 57.0.20). The example keeps
  `expo-build-properties` `ios.enableSceneSupport` for Xcode 27 builds.

## [2.0.0] - 2026-09-19

Honesty release: the 1.x API surface was mostly stubs. Everything that remains "working" is now
real and covered by the example app's self-test; everything else rejects loudly.

### Breaking

- Requires Expo SDK 57 (React Native 0.86, New Architecture only) and iOS/tvOS 16.4+.
- `createComputePipelineState(functionName)` is now `createComputePipelineState(libraryId, functionName)`
  and resolves with `{ id, functionName, threadExecutionWidth, maxTotalThreadsPerThreadgroup }`.
- `createRenderPipelineState` requires `libraryId` and `vertexFunction`.
- `takeScreenshot()` resolves with `{ width, height, base64 | uri }`.
- Buffers and textures default to Shared storage.
- Mesh, animation, scene/camera/lighting and the whole 2D canvas API reject with
  `ERR_NOT_IMPLEMENTED` instead of resolving with random ids; marked `@experimental`/`@deprecated`.
- Android and web: `isMetalAvailable()` is `false` and every async method rejects with
  `ERR_METAL_UNAVAILABLE` (the OpenGL ES / WebGL shims were removed).
- Removed the template leftovers `hello()`, `setValueAsync()` and the never-emitted module events.

### Added

- `createShaderLibrary` keeps the compiled `MTLLibrary`; compiler errors surface the compiler log
  (`ERR_SHADER_COMPILATION`). `getShaderLibraryFunctionNames`, `releaseShaderLibrary`.
- `dispatchCompute(pipelineId, bufferIds, threadgroups, options?)` runs a kernel and reports GPU time.
- `readTexture`, `releaseComputePipelineState`, `R32Float` pixel format, `paused` view prop,
  view-ref methods `takeScreenshot()` / `renderFrame()`.
- `getPerformanceInfo` reports real data: GPU times from `gpuStartTime`/`gpuEndTime`, frame
  intervals, device name, `recommendedMaxWorkingSetSize`, `currentAllocatedSize`, resource counts.
- Binary arguments use native ArrayBuffer support (any `ArrayBuffer` or typed array), results are
  `ArrayBuffer`s.
- Example app: compute doubling, texture round trip and MTKView screenshot demo with an automatic
  self-test that logs `MUNIM_METALKIT_SELFTEST {json}`.

### Fixed

- `updateBuffer`/`getBufferContents`/`updateTexture` on Private resources (now via blit) instead
  of touching `contents()` / `replace(region:)` on GPU-only memory.
- Crash (`baseAddress!`) on empty data; writes and regions are bounds-checked.
- `createRenderPipelineState` never set a vertex function.
- `Depth24Unorm_Stencil8` was silently mapped to `Depth32Float_Stencil8`; it is now rejected on iOS.
- Resource dictionaries were mutated from concurrent async calls without a lock.
- The view called `makeDefaultLibrary()` without shipping any shader; it now compiles a built-in
  shader from source and actually draws.
- `SCNRenderer.render(atTime:)` was called outside any render pass (drew nothing); SceneKit removed.
- View props were stored but never applied to the `MTKView`.
- Swift 6 language mode with data-race checking.

## [0.1.0] - 2024-01-XX

### Added

- Initial release of Munim MetalKit React Native package
- Complete MetalKit API coverage for iOS, Android, and Web platforms
- Texture management with full pixel format support
- Buffer management for vertices, indices, and uniforms
- Shader compilation and management system
- 3D mesh loading and rendering capabilities
- Animation system with timing functions
- Scene management with cameras, lighting, and materials
- Cross-platform rendering support:
  - iOS: Native MetalKit implementation
  - Android: OpenGL ES implementation
  - Web: WebGL fallback
- Performance monitoring and optimization tools
- Comprehensive TypeScript type definitions
- Example application showcasing all features
- Full documentation and API reference

### Features

- **Device Information**: Check Metal/OpenGL availability and get device capabilities
- **Texture Management**: Create, load, update, and manage textures
- **Buffer Management**: Handle vertex, index, and uniform buffers
- **Shader Support**: Compile and manage vertex, fragment, and compute shaders
- **Mesh Rendering**: Load and render 3D meshes in multiple formats
- **Animation System**: Create and control complex animations
- **Scene Management**: Full 3D scene support with cameras and lighting
- **Rendering Control**: Start, stop, pause, and resume rendering
- **Utility Functions**: Screenshot capture and performance monitoring
- **Event System**: Real-time events for rendering, errors, and animations

### Supported Formats

- **Pixel Formats**: RGBA8Unorm, BGRA8Unorm, RGB10A2Unorm, RG11B10Float, RGB9E5Float, RGBA16Float, RGBA32Float, Depth32Float, Depth24Unorm_Stencil8, Depth32Float_Stencil8
- **Primitive Types**: Point, Line, LineStrip, Triangle, TriangleStrip
- **Mesh Formats**: OBJ, PLY, STL (planned)
- **Animation Timing**: Linear, EaseIn, EaseOut, EaseInEaseOut, Default

### Platform Support

- **iOS**: 15.1+ with Metal support
- **Android**: API 21+ with OpenGL ES 2.0+
- **Web**: Modern browsers with WebGL support

### Dependencies

- React Native 0.81.4+
- Expo SDK 54+
- TypeScript 5.9+

### Breaking Changes

- None (initial release)

### Deprecated

- None

### Removed

- None

### Fixed

- None

### Security

- Secure texture loading from URLs
- Safe buffer management
- Proper resource cleanup
