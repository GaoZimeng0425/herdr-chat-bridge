import { describe, expect, test } from "bun:test";
import { Config } from "../src/config";

describe("Config", () => {
  test("空对象走默认值", () => {
    const config = Config.parse({});
    expect(config.listen).toBe("100.119.43.15:7790");
    expect(config.historyLimit).toBe(50);
    expect(config.hcCommand).toEqual(["hc", "connect"]);
  });

  test("显式配置覆盖默认值", () => {
    const config = Config.parse({ listen: "127.0.0.1:7800", historyLimit: 100 });
    expect(config.listen).toBe("127.0.0.1:7800");
    expect(config.historyLimit).toBe(100);
  });
});
