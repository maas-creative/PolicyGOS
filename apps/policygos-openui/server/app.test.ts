import { buildPolicyDatasetFixture } from "@policygos/policy-schema";
import { describe, expect, it, vi } from "vitest";
import { createPolicyApi } from "./app.js";
import {
  assertProviderAllowed,
  createReportMetaProvider,
  readServerConfig
} from "./config.js";
import type { UsageEvent } from "./usage.js";

describe("PolicyGOS API", () => {
  it("reports local-only runtime state", async () => {
    const app = createPolicyApi(readServerConfig({}));
    const healthResponse = await app.request("/api/health");
    expect(healthResponse.status).toBe(200);
    await expect(healthResponse.json()).resolves.toEqual({
      status: "healthy",
      service: "policygos-openui-api",
      authRequired: false
    });
    expect(healthResponse.headers.get("content-security-policy")).toContain(
      "frame-ancestors 'none'"
    );

    const response = await app.request("/api/runtime");
    expect(response.status).toBe(200);
    await expect(response.json()).resolves.toMatchObject({
      service: "policygos-openui-api",
      deployment: "local",
      localOnly: true,
      reportMeta: {
        provider: "local",
        model: "qwen/qwen3.6-27b",
        host: "http://127.0.0.1:1234"
      },
      openUi: {
        model: "qwen/qwen3.6-27b",
        host: "http://127.0.0.1:1234"
      },
      ocr: { host: "http://127.0.0.1:8000" },
      retention: {
        server: "request-only",
        browser: "until-workspace-is-cleared"
      }
    });
  });

  it("requires a named bearer token in public deployment", async () => {
    const token = "a".repeat(64);
    const config = readServerConfig({
      POLICYGOS_DEPLOYMENT: "public",
      POLICYGOS_ACCESS_TOKENS: JSON.stringify({ reviewer: token }),
      OCR_API_TOKEN: "b".repeat(64),
      OPENAI_MODEL: "test-model"
    });
    const app = createPolicyApi(config, {
      writeAudit: async () => undefined
    });

    const health = await app.request("/api/health");
    await expect(health.json()).resolves.toMatchObject({ authRequired: true });

    const denied = await app.request("/api/runtime");
    expect(denied.status).toBe(401);

    const session = await app.request("/api/session", {
      headers: { Authorization: `Bearer ${token}` }
    });
    expect(session.status).toBe(200);
    await expect(session.json()).resolves.toEqual({ subject: "reviewer" });
  });

  it("fails closed when public deployment secrets are missing", () => {
    expect(() =>
      readServerConfig({ POLICYGOS_DEPLOYMENT: "public" })
    ).toThrow("POLICYGOS_ACCESS_TOKENS");
  });

  it("rejects non-PDF upload content before contacting OCR", async () => {
    const fetchImpl = async () => {
      throw new Error("OCR must not be called");
    };
    const app = createPolicyApi(readServerConfig({}), {
      fetch: fetchImpl as typeof fetch
    });
    const form = new FormData();
    form.set(
      "file",
      new File(["not a pdf"], "spoofed.pdf", { type: "application/pdf" })
    );

    const response = await app.request("/api/ocr/analyze", {
      method: "POST",
      body: form
    });

    expect(response.status).toBe(415);
    await expect(response.json()).resolves.toEqual({
      error: "Uploaded file is not a PDF"
    });
  });

  it("blocks remote providers in local-only mode", () => {
    expect(() =>
      assertProviderAllowed("https://api.example.test/v1", true)
    ).toThrow("POLICYGOS_LOCAL_ONLY");
    expect(() =>
      assertProviderAllowed("http://127.0.0.1:1234/v1", true)
    ).not.toThrow();
  });

  it("blocks explicitly remote Gemini processing in local-only mode", () => {
    expect(() =>
      createReportMetaProvider({
        REPORTMETA_PROVIDER: "gemini",
        POLICYGOS_LOCAL_ONLY: "true",
        GEMINI_API_KEY: "test",
        GEMINI_MODEL: "test"
      })
    ).toThrow("POLICYGOS_LOCAL_ONLY");
  });

  it("does not trust malformed client request IDs", async () => {
    const app = createPolicyApi(readServerConfig({}), {
      writeAudit: async () => undefined,
      writeUsage: async () => undefined
    });
    const invalid = await app.request("/api/health", {
      headers: { "X-Request-Id": "untrusted id with spaces" }
    });
    expect(invalid.headers.get("x-request-id")).toMatch(
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/
    );
    const valid = await app.request("/api/health", {
      headers: { "X-Request-Id": "client-request-123" }
    });
    expect(valid.headers.get("x-request-id")).toBe("client-request-123");
  });

  it("uses the server provider key instead of the caller token and logs append-only usage", async () => {
    const accessToken = "a".repeat(64);
    const providerKey = "sk-test-provider-secret";
    const program =
      'root = PolicySummary(null, "project-1", [comparison])\n' +
      'comparison = MetricComparison("indicator-1", ["metric-target"])';
    let providerAuthorization: string | null = null;
    const fetchMock = vi.fn<typeof fetch>().mockImplementation(async (_url, init) => {
      providerAuthorization = new Headers(init?.headers).get("authorization");
      return Response.json({
        model: "composer-model",
        choices: [{ message: { content: JSON.stringify({ program }) } }],
        usage: { prompt_tokens: 321, completion_tokens: 87 }
      });
    });
    const usageEvents: UsageEvent[] = [];
    const app = createPolicyApi(
      readServerConfig({
        POLICYGOS_DEPLOYMENT: "public",
        POLICYGOS_ACCESS_TOKENS: JSON.stringify({ reviewer: accessToken }),
        OCR_API_TOKEN: "b".repeat(64),
        OPENAI_MODEL: "extractor",
        OPENAI_API_KEY: providerKey
      }),
      {
        fetch: fetchMock,
        writeAudit: async () => undefined,
        writeUsage: async (event) => {
          usageEvents.push(event);
        }
      }
    );

    const response = await app.request("/api/openui/generate", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${accessToken}`,
        "X-Request-Id": "req-openui-1"
      },
      body: JSON.stringify({
        dataset: buildPolicyDatasetFixture(),
        question: "説明してください",
        audience: "resident"
      })
    });
    expect(response.status).toBe(200);
    const body = await response.text();
    expect(body).toBe(program);
    expect(providerAuthorization).toBe(`Bearer ${providerKey}`);
    expect(providerAuthorization).not.toContain(accessToken);
    expect(usageEvents).toEqual([
      expect.objectContaining({
        requestId: "req-openui-1",
        subject: "reviewer",
        operation: "openui.generate",
        provider: "openai-compatible",
        model: "composer-model",
        inputTokens: 321,
        outputTokens: 87,
        durationMs: expect.any(Number)
      })
    ]);
    expect(body).not.toContain(providerKey);
    expect(JSON.stringify(usageEvents)).not.toContain(providerKey);
  });

  it("does not expose provider credentials in upstream error bodies", async () => {
    const providerKey = "sk-test-provider-secret";
    const consoleError = vi.spyOn(console, "error").mockImplementation(() => undefined);
    try {
      const app = createPolicyApi(
        readServerConfig({
          OPENAI_MODEL: "extractor",
          OPENAI_API_KEY: providerKey
        }),
        {
          fetch: (async () => new Response("unauthorized", { status: 401 })) as typeof fetch,
          writeAudit: async () => undefined,
          writeUsage: async () => undefined
        }
      );
      const response = await app.request("/api/openui/generate", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          dataset: buildPolicyDatasetFixture(),
          question: "説明してください",
          audience: "resident"
        })
      });
      expect(response.status).toBe(502);
      const body = await response.text();
      expect(body).not.toContain(providerKey);
      expect(JSON.stringify(consoleError.mock.calls)).not.toContain(providerKey);
    } finally {
      consoleError.mockRestore();
    }
  });

  it("records reportmeta token usage and cost for reconciliation", async () => {
    const usageEvents: UsageEvent[] = [];
    const app = createPolicyApi(readServerConfig({}), {
      reportMetaProvider: {
        name: "fixture",
        generate: async () => ({
          value: buildPolicyDatasetFixture(),
          model: "fixture-model",
          inputTokens: 111,
          outputTokens: 222,
          cost: 0.5,
          finishReason: "completed"
        })
      },
      writeAudit: async () => undefined,
      writeUsage: async (event) => {
        usageEvents.push(event);
      }
    });
    const response = await app.request("/api/reportmeta/extract", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Request-Id": "req-extract-1"
      },
      body: JSON.stringify({
        documents: [
          {
            documentId: "document-1",
            fileName: "evaluation.pdf",
            ocr: {
              schemaVersion: "reportmeta-ocr-input-v1",
              sourceSchemaVersion: "ocr-backend-v1",
              classification: "digital_text_pdf",
              extractionPath: "pdf_text_fast_path",
              engine: { primary: "pymupdf", ocr: null },
              metadata: {},
              pages: [
                {
                  pageNumber: 1,
                  text: "地域移動支援事業。地域の移動手段を確保する。住民。利用者満足度。成果指標の目標値は80%とする。",
                  layoutText: "地域移動支援事業。地域の移動手段を確保する。住民。利用者満足度。成果指標の目標値は80%とする。",
                  extractionMode: "digital",
                  ocrEngine: null,
                  blocks: [],
                  tables: []
                },
                {
                  pageNumber: 2,
                  text: "地域移動支援事業。利用者満足度。令和7年度の実績値は76%であった。",
                  layoutText: "地域移動支援事業。利用者満足度。令和7年度の実績値は76%であった。",
                  extractionMode: "digital",
                  ocrEngine: null,
                  blocks: [],
                  tables: []
                }
              ]
            }
          }
        ]
      })
    });
    expect(response.status).toBe(200);
    expect(usageEvents).toEqual([
      expect.objectContaining({
        requestId: "req-extract-1",
        subject: "local-reviewer",
        operation: "reportmeta.extract",
        provider: "fixture",
        model: "fixture-model",
        inputTokens: 111,
        outputTokens: 222,
        cost: 0.5,
        durationMs: expect.any(Number)
      })
    ]);
  });
});
