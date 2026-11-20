import { z } from "zod";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

export const Config = z.object({
  listen: z.string().default("100.119.43.15:7790"),
  historyLimit: z.number().int().positive().default(50),
  // launchd 的 PATH 很短，正式部署时写绝对路径（~/.local/bin/hc）
  hcCommand: z.array(z.string()).default(["hc", "connect"]),
  // 可选：tailscale whois 登录名精确匹配（只放行自己 tailnet 账号的设备）
  tailnetUser: z.string().optional(),
});

export type Config = z.infer<typeof Config>;

export function configPath(): string {
  return join(homedir(), ".config", "herdr-chat-bridge", "config.json");
}

export function loadConfig(path = configPath()): Config {
  let raw = "{}";
  try {
    raw = readFileSync(path, "utf8");
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code !== "ENOENT") throw err;
    // 文件不存在 → 全走默认值
  }
  return Config.parse(JSON.parse(raw));
}
