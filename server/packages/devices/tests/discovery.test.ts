import { expect, test } from "bun:test";
import { parseDiscovery } from "../src/android/discovery.ts";

test("reads an emulator's gRPC port and token, and ignores one started without gRPC", () => {
  const ini = "avd.name=mml-pixel\ngrpc.port=8554\ngrpc.token=abc=def\nport.adb=5555\n";
  expect(parseDiscovery(ini)).toEqual({
    avd: "mml-pixel",
    grpcPort: 8554,
    grpcToken: "abc=def",
    consolePort: null,
  });
  expect(parseDiscovery("avd.name=mml-pixel\nport.adb=5555\n")).toBeNull();
});
