import { chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { join, dirname } from "node:path";
import { homedir } from "node:os";

export function defaultTokenPath(): string {
  return join(homedir(), ".config", "herdr-chat-bridge", "token");
}

/**
 * 读取（或首次生成）鉴权 token：32 字节 hex，权限 600（技术方案 §5.1）。
 * 生成后打印一次，配置到手机端。
 */
export function ensureToken(path = defaultTokenPath()): string {
  if (existsSync(path)) return readFileSync(path, "utf8").trim();
  const token = randomBytes(32).toString("hex");
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, token, { mode: 0o600 });
  chmodSync(path, 0o600); // 防止被 umask 抬高
  return token;
}
