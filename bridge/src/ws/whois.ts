import { spawn } from "node:child_process";

export type WhoisOptions = {
  /** 缺省 ["tailscale","whois"]；测试注入 fake 脚本。 */
  command?: string[];
  /** 配了就要求 whois 的登录名与之完全一致（只放行自己 tailnet 账号的设备）。 */
  expectedUser?: string;
};

/**
 * `tailscale whois <ip>` 的解析与判定（技术方案 §5.1 的第二层校验）。
 * 输出是人读格式，User 段的 Name 行即对端账号。
 * loopback 是本机自己，直接放行；命令失败抛错——由连接层按 4403 拒绝，绝不静默放行。
 */
export function makeWhoisVerifier(opts: WhoisOptions = {}): (ip: string) => Promise<boolean> {
  const command = opts.command ?? ["tailscale", "whois"];
  return async (ip: string): Promise<boolean> => {
    if (ip === "127.0.0.1" || ip === "::1" || ip === "::ffff:127.0.0.1") return true;
    const [cmd, ...args] = command;
    const text = await new Promise<string>((resolve, reject) => {
      const child = spawn(cmd, [...args, ip], { stdio: ["ignore", "pipe", "pipe"] });
      let out = "";
      child.stdout.on("data", (c) => (out += c));
      child.on("error", reject);
      child.on("close", (code) =>
        code === 0 ? resolve(out) : reject(new Error(`whois exit ${code}`)),
      );
    });
    const user = parseUser(text);
    if (!user) return false; // whois 成功但解析不出用户：当未知对端
    return opts.expectedUser ? user === opts.expectedUser : true;
  };
}

/** 从 whois 人读输出里取 User 段的 Name。 */
export function parseUser(text: string): string | null {
  const m = text.match(/^User:\s*\n\s+Name:\s+(\S+)/m);
  return m?.[1] ?? null;
}

/**
 * 启动时校验监听地址（技术方案 §7）：非 loopback 的监听地址必须等于
 * `tailscale ip -4` 之一；对不上拒绝启动（返回 false），绝不退回监听所有网卡。
 */
export async function checkListenHost(
  host: string,
  ips: () => Promise<string[]> = tailscaleIpv4,
): Promise<boolean> {
  if (host === "127.0.0.1" || host === "localhost" || host === "::1") return true;
  let list: string[];
  try {
    list = await ips();
  } catch {
    return false; // tailscale 不可用：不允许绑非 loopback 地址
  }
  return list.includes(host);
}

async function tailscaleIpv4(): Promise<string[]> {
  return new Promise((resolve, reject) => {
    const child = spawn("tailscale", ["ip", "-4"], { stdio: ["ignore", "pipe", "pipe"] });
    let out = "";
    child.stdout.on("data", (c) => (out += c));
    child.on("error", reject);
    child.on("close", (code) => (code === 0 ? resolve(out.trim().split(/\s+/).filter(Boolean)) : reject(new Error("tailscale ip failed"))));
  });
}
