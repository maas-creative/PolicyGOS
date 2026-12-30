import { appendFile, mkdir } from "node:fs/promises";
import { dirname } from "node:path";

export interface UsageEvent {
  timestamp: string;
  requestId: string;
  subject: string;
  operation: "reportmeta.extract" | "openui.generate";
  provider: string;
  model: string;
  inputTokens?: number;
  outputTokens?: number;
  cost?: number | null;
  durationMs: number;
}

export function createUsageWriter(path: string) {
  return async (event: UsageEvent): Promise<void> => {
    const line = `${JSON.stringify(event)}\n`;
    if (!path) {
      console.info(line.trim());
      return;
    }
    await mkdir(dirname(path), { recursive: true });
    await appendFile(path, line, { encoding: "utf8", mode: 0o600 });
  };
}
