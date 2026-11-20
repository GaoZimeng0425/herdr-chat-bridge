/** tool_use 摘要与 tool_result 预览的生成规则（技术方案 §4.2）。 */

const SUMMARY_LIMIT = 80;
const PREVIEW_LIMIT = 500;

/** 一行可折叠的工具摘要：Bash 取 description/command，文件类工具取文件名，其余用工具名。 */
export function toolSummary(name: string, input: unknown): string {
  const inp = (input ?? {}) as Record<string, unknown>;
  if (name === "Bash") {
    const picked = str(inp.description) ?? str(inp.command);
    return truncate(picked ?? name, SUMMARY_LIMIT);
  }
  const filePath = str(inp.file_path) ?? str(inp.path) ?? str(inp.notebook_path);
  if (filePath) return filePath.split("/").pop() ?? filePath;
  return name;
}

/** tool_result.content（字符串或 [{type:"text",text}] 数组）→ 前 500 字符预览。 */
export function resultPreview(content: unknown): string {
  let text: string;
  if (typeof content === "string") text = content;
  else if (Array.isArray(content)) {
    text = content
      .map((b) => ((b as { type?: string }).type === "text" ? str((b as { text?: unknown }).text) ?? "" : ""))
      .join("\n");
  } else text = "";
  return truncate(text, PREVIEW_LIMIT);
}

function str(v: unknown): string | undefined {
  return typeof v === "string" ? v : undefined;
}

function truncate(s: string, limit: number): string {
  return s.length > limit ? `${s.slice(0, limit)}…` : s;
}
