import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { createUsageWriter } from "./usage.js";

describe("usage log", () => {
  it("appends usage events without overwriting prior records", async () => {
    const directory = await mkdtemp(join(tmpdir(), "policygos-usage-"));
    const path = join(directory, "usage.jsonl");
    try {
      const writeUsage = createUsageWriter(path);
      const base = {
        timestamp: "2026-07-31T00:00:00.000Z",
        requestId: "req-1",
        subject: "reviewer",
        operation: "reportmeta.extract" as const,
        provider: "openai-compatible",
        model: "model-1",
        durationMs: 10
      };
      await writeUsage({ ...base, inputTokens: 100, outputTokens: 20, cost: null });
      await writeUsage({
        ...base,
        requestId: "req-2",
        operation: "openui.generate",
        model: "model-2",
        inputTokens: 50,
        outputTokens: 30,
        cost: null
      });

      const lines = (await readFile(path, "utf8")).trim().split("\n");
      expect(lines).toHaveLength(2);
      expect(JSON.parse(lines[0]!)).toMatchObject({
        requestId: "req-1",
        model: "model-1",
        inputTokens: 100
      });
      expect(JSON.parse(lines[1]!)).toMatchObject({
        requestId: "req-2",
        model: "model-2",
        outputTokens: 30
      });
    } finally {
      await rm(directory, { recursive: true, force: true });
    }
  });
});
