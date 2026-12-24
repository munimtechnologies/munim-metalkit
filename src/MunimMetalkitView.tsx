import * as React from "react";
import { StyleSheet } from "react-native";
import {
  callback,
  getHostComponent,
  type HybridRef,
} from "react-native-nitro-modules";

import MunimMetalkitViewConfig from "./specs/MunimMetalkitViewConfig.json";
import type {
  MunimMetalkitViewProps,
  MunimMetalkitViewRef,
  ScreenshotOptions,
} from "./MunimMetalkit.types";
import { call, makeError, toScreenshot } from "./internal";
import { toNativeViewProps, VIEW_PROP_NAMES } from "./viewProps";
import type { NativeFrameStats } from "./specs/MunimMetalkit.nitro";
import type {
  MetalViewMethods,
  MetalViewProps,
  NativeAnimationEvent,
  NativeErrorEvent,
  NativeLoadEvent,
} from "./specs/MunimMetalkitView.nitro";

const NativeView = getHostComponent<MetalViewProps, MetalViewMethods>(
  "MunimMetalkitView",
  () => MunimMetalkitViewConfig,
);

type NativeViewRef = HybridRef<MetalViewProps, MetalViewMethods>;

/** Drops the props `toNativeViewProps` converts. */
function omitViewProps(
  props: Record<string, unknown>,
): Record<string, unknown> {
  const result: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(props)) {
    if (!VIEW_PROP_NAMES.has(key)) {
      result[key] = value;
    }
  }
  return result;
}

function nullable<T>(value: T | undefined): T | null {
  return value === undefined ? null : value;
}

/**
 * An MTKView. By default it renders the package's built-in shader (a rotating RGB triangle); with
 * `renderPipelineId` (and optionally `computePipelineId`) it renders the app's own shaders, and with
 * `scene` meshes and lights, every display-link frame without calling JavaScript. Use a ref to call `takeScreenshot()` /
 * `renderFrame()`.
 */
const MunimMetalkitView = React.forwardRef<
  MunimMetalkitViewRef,
  MunimMetalkitViewProps
>(function MunimMetalkitViewImpl(props, ref) {
  const { style, onLoad, onRender, onError, onAnimationComplete, ...rest } =
    props;
  // Metal props are converted (structured sizes/colors -> arrays); any other prop (testID,
  // accessibility, ...) is passed through as before.
  const forwarded = { ...omitViewProps(rest), ...toNativeViewProps(props) };

  // Event handlers are read through a ref so the native callbacks stay stable across renders.
  const handlers = React.useRef({
    onLoad,
    onRender,
    onError,
    onAnimationComplete,
  });
  handlers.current = { onLoad, onRender, onError, onAnimationComplete };

  const nativeRef = React.useRef<NativeViewRef | null>(null);
  const native = React.useMemo(
    () => ({
      hybridRef: callback((view: NativeViewRef) => {
        nativeRef.current = view;
      }),
      onLoad: callback((event: NativeLoadEvent) => {
        handlers.current.onLoad?.({
          nativeEvent: { deviceName: event.deviceName },
        });
      }),
      onRender: callback((event: NativeFrameStats) => {
        handlers.current.onRender?.({
          nativeEvent: {
            frameTime: event.frameTime,
            fps: event.fps,
            gpuFrameTime: nullable(event.gpuFrameTime),
            lastComputeGpuTime: nullable(event.lastComputeGpuTime),
            framesRendered: event.framesRendered,
            drawCallCount: event.drawCallCount,
            triangleCount: event.triangleCount,
          },
        });
      }),
      onError: callback((event: NativeErrorEvent) => {
        handlers.current.onError?.({
          nativeEvent: { error: event.error, code: event.code },
        });
      }),
      onAnimationComplete: callback((event: NativeAnimationEvent) => {
        handlers.current.onAnimationComplete?.({
          nativeEvent: {
            animationId: event.animationId,
            completed: event.completed,
          },
        });
      }),
    }),
    [],
  );

  React.useImperativeHandle(ref, () => {
    const view = () => {
      const current = nativeRef.current;
      if (!current) {
        throw makeError(
          "ERR_INVALID_ARGUMENT",
          "MunimMetalkitView is not mounted.",
        );
      }
      return current;
    };
    return {
      takeScreenshot: (options?: ScreenshotOptions) =>
        call(async () => toScreenshot(await view().takeScreenshot(options))),
      renderFrame: () => call(() => view().renderFrame()),
    };
  }, []);

  return (
    <NativeView
      {...forwarded}
      style={[styles.fill, style]}
      hybridRef={native.hybridRef}
      onLoad={native.onLoad}
      onRender={native.onRender}
      onError={native.onError}
      onAnimationComplete={native.onAnimationComplete}
    />
  );
});

const styles = StyleSheet.create({ fill: { flex: 1 } });

export default MunimMetalkitView;
