import ael
import ael.ref
import ael.impl

# --- Invariants: API Server ---

ael.Invariant("public_deployment_fails_closed") {
    category = "security"
    scope = [ref.component("api_server")]
    title = "Public deployment fails closed without strong secrets"
    statement = "Public mode refuses to start when access tokens are missing, shorter than 32 characters, duplicated across subjects, or when the OCR token is shorter than 32 characters, and API calls require a valid named bearer token."
}

ael.Invariant("remote_providers_blocked_in_local_only") {
    category = "security"
    scope = [ref.component("api_server")]
    title = "Local-only mode blocks remote model providers"
    statement = "While POLICYGOS_LOCAL_ONLY is true, server configuration and OpenUI generation reject any model provider URL whose host is not loopback."
}

ael.Invariant("invalid_upload_rejected_before_ocr") {
    category = "safety"
    scope = [ref.component("api_server")]
    title = "Invalid uploads are rejected before contacting OCR"
    statement = "The OCR analyze endpoint enforces the 50MB limit and PDF magic bytes before constructing the OCR adapter request."
}

ael.Invariant("openui_generation_uses_confirmed_values") {
    category = "safety"
    scope = [ref.component("api_server")]
    title = "OpenUI generation uses only confirmed evidence-bound values"
    statement = "The OpenUI endpoint rejects requests with no confirmed or corrected evidence-bound metric values, prompts the model with only confirmed bindings, bounds output to structured JSON, and rejects incomplete programs."
}

# --- API Server Component ---

ael.Component("api_server") {
    runtime = "node_hono_http_server"
    title = "PolicyGOS Node API server"
    statement = "Loads and validates server configuration, enforces bearer auth and rate limits in public mode, applies security headers, bounds uploads, records metadata-only audit events, and exposes OCR, ReportMeta, OpenUI, and static app routes."
    implements = [ref.interface("policygos_http_api")]
    satisfies = [ref.requirement("authenticated_public_operation")]
    consumes = [
        ref.interface("reportmeta_extraction")
        ref.interface("normalized_ocr_document_v1")
        ref.interface("policy_openui_dsl")
        ref.interface("policy_dataset_v1")
    ]
    preserves = [
        ref.invariant("public_deployment_fails_closed")
        ref.invariant("remote_providers_blocked_in_local_only")
        ref.invariant("invalid_upload_rejected_before_ocr")
        ref.invariant("openui_generation_uses_confirmed_values")
    ]
    uses = [
        ael.Use(ref.component("reportmeta")) {
            purpose = "Extracts grounded PolicyDataset results and surfaces ReportMetaError as HTTP 422."
        }
        ael.Use(ref.component("policy_schema")) {
            purpose = "Validates request datasets and returns PolicyDataset contracts."
        }
        ael.Use(ref.component("document_ocr_adapter")) {
            purpose = "Validates uploads and calls the OCR backend over HTTP."
        }
        ael.Use(ref.component("openui_library")) {
            purpose = "Reuses the OpenUI system prompt and strict response validator."
        }
        ael.Use(ref.component("hono_http")) {
            purpose = "Provides HTTP routing, body limits, streaming, static serving, and Node server binding."
        }
        ael.Use(ref.component("zod_lib")) {
            purpose = "Validates API request payloads and maps ZodError to HTTP 400."
        }
        ael.Use(ref.component("node_runtime")) {
            purpose = "Uses Node crypto, filesystem, and URL primitives for request IDs, audit logs, and static assets."
        }
    ]
    forbids = [
        ael.Forbid(ref.component("web_client")) {
            per = [ref.constraint("browser_never_holds_server_secrets")]
            reason = "Server code must never import browser app modules or reverse the client/server boundary."
        }
        ael.Forbid(ref.component("document_ocr_service")) {
            per = [ref.decision("ocr_protocol_behind_adapter")]
            reason = "The API server reaches OCR only through the adapter HTTP client, never by importing Python service code."
        }
        ael.Forbid(ref.component("project_scripts")) {
            reason = "Runtime server code must not depend on evaluation or fixture scripts."
        }
    ]
}

ael.State(ref.component("api_server"), "ocr_concurrency_slots") {
    form = "pool"
    persistence = "memory"
    access = "owner_only"
    concurrency = "mutex"
    title = "In-flight OCR concurrency counter"
    statement = "Counts active synchronous OCR requests per server process and rejects excess requests with HTTP 503 and Retry-After 15."
    preserves = [ref.invariant("invalid_upload_rejected_before_ocr")]
}

ael.State(ref.component("api_server"), "auth_rate_windows") {
    form = "cache"
    persistence = "memory"
    access = "owner_only"
    concurrency = "single_owner"
    invalidation = "Each subject's fixed 60-second window resets after one minute; state is process-local."
    title = "Per-subject authentication rate windows"
    statement = "Tracks request counts per authenticated subject to enforce POLICYGOS_RATE_LIMIT_PER_MINUTE with HTTP 429."
    preserves = [ref.invariant("public_deployment_fails_closed")]
}

ael.Operation(ref.component("api_server"), "load_server_config") {
    title = "Load server configuration and validate deployment posture"
    statement = "Reads environment variables, validates deployment mode, tokens, ports, limits, provider URLs, and creates the configured ReportMeta provider."
    effects = { forbids = ["io"] }
    post = [
        "Public deployment rejects missing or weak access and OCR tokens and missing model configuration."
        "Local-only mode rejects remote provider URLs."
    ]
    errors = {
        InvalidConfig = "Thrown for unsupported deployment/provider values, non-positive limits, missing public secrets, or blocked remote providers."
    }
    preserves = [
        ref.invariant("public_deployment_fails_closed")
        ref.invariant("remote_providers_blocked_in_local_only")
    ]
}

ael.Operation(ref.component("api_server"), "authenticate_request") {
    title = "Authenticate API requests and enforce rate limits"
    statement = "In local mode assigns the local-reviewer subject; in public mode resolves a bearer token by constant-time hash comparison and enforces the per-subject rate window."
    reads = [ref.component("api_server").state("auth_rate_windows")]
    writes = [ref.component("api_server").state("auth_rate_windows")]
    post = [
        "Public requests without a valid named bearer token receive HTTP 401 with WWW-Authenticate."
        "Requests exceeding the per-minute limit receive HTTP 429 with Retry-After 60."
    ]
    preserves = [ref.invariant("public_deployment_fails_closed")]
}

ael.Operation(ref.component("api_server"), "serve_http_api") {
    title = "Serve PolicyGOS API and built app"
    statement = "Applies security headers, audit middleware, auth, body limits, OCR/reportmeta/openui routes, error mapping, and static SPA fallback."
    reads = [ref.component("api_server").state("ocr_concurrency_slots")]
    writes = [ref.component("api_server").state("ocr_concurrency_slots")]
    effects = ["io", "allocates"]
    post = [
        "Every response carries request ID and security headers including CSP frame-ancestors none and nosniff."
        "Audit events contain only timestamp, request ID, subject, action, status, and duration."
        "Oversized uploads return 413 and non-PDF uploads return 415 before OCR transport."
    ]
    preserves = [
        ref.invariant("invalid_upload_rejected_before_ocr")
        ref.invariant("openui_generation_uses_confirmed_values")
        ref.invariant("public_deployment_fails_closed")
    ]
}

ael.Operation(ref.component("api_server"), "generate_openui_program") {
    title = "Request and validate a bounded OpenUI program"
    statement = "Sends confirmed metric bindings to the configured OpenUI model with a strict JSON Schema response, a 120-second abort timeout, and allowlist validation of the returned program."
    effects = ["io"]
    pre = [
        "At least one confirmed or corrected metric value with evidence exists in the dataset."
        "POLICYGOS_LOCAL_ONLY permits the configured provider URL."
    ]
    post = [
        "Returns only a program accepted by validatePolicyOpenUiResponse."
        "Incomplete, invalid, or refusal-like responses throw instead of streaming untrusted output."
    ]
    preserves = [
        ref.invariant("remote_providers_blocked_in_local_only")
        ref.invariant("openui_generation_uses_confirmed_values")
    ]
}

# --- Invariant: Web Client ---

ael.Invariant("workspace_persistence_is_owner_scoped") {
    category = "consistency"
    scope = [ref.component("web_client")]
    title = "Browser workspace persistence is owner-scoped"
    statement = "Saved datasets and source PDFs live in IndexedDB under the active subject; switching subjects clears the previous workspace and source PDFs before recording the new owner."
}

# --- Web Client Component ---

ael.Component("web_client") {
    runtime = "browser_react_spa"
    title = "PolicyGOS browser review workspace"
    statement = "Authenticates with an in-memory bearer token, calls the same-origin API, persists datasets and source PDFs in IndexedDB, supports human review, and renders OpenUI explanations through the allowlisted library."
    satisfies = [
        ref.requirement("browser_review_and_explanation")
        ref.requirement("evidence_grounded_policy_dataset")
    ]
    consumes = [
        ref.interface("policygos_http_api")
        ref.interface("policy_dataset_v1")
        ref.interface("normalized_ocr_document_v1")
        ref.interface("policy_openui_dsl")
    ]
    preserves = [ref.invariant("workspace_persistence_is_owner_scoped")]
    uses = [
        ael.Use(ref.component("policy_schema")) {
            purpose = "Builds fixtures, applies review transitions, and validates persisted datasets."
        }
        ael.Use(ref.component("openui_library")) {
            purpose = "Renders validated OpenUI programs with allowlisted components and actions."
        }
        ael.Use(ref.component("document_ocr_adapter")) {
            purpose = "Uses the normalized OCR document schema for API responses."
        }
        ael.Use(ref.component("react_ui")) {
            purpose = "Renders the React application shell and OpenUI components."
        }
        ael.Use(ref.component("zod_lib")) {
            purpose = "Validates API response envelopes."
        }
    ]
    forbids = [
        ael.Forbid(ref.component("api_server")) {
            per = [
                ref.constraint("browser_never_holds_server_secrets")
                ref.decision("public_deployment_fails_closed")
            ]
            reason = "Browser bundles must never import server config, audit, auth, or Hono code that reads environment secrets."
        }
        ael.Forbid(ref.component("reportmeta")) {
            per = [ref.constraint("browser_never_holds_server_secrets")]
            reason = "Model provider adapters and extraction grounding stay server-side and must never enter browser bundles."
        }
        ael.Forbid(ref.component("document_ocr_service")) {
            reason = "Browser code calls the same-origin API rather than importing Python OCR modules."
        }
        ael.Forbid(ref.component("project_scripts")) {
            reason = "Application runtime must not depend on evaluation or fixture scripts."
        }
        ael.Forbid(ref.component("node_runtime")) {
            per = [ref.constraint("browser_never_holds_server_secrets")]
            reason = "Browser bundles cannot import Node built-in modules."
        }
    ]
}

ael.State(ref.component("web_client"), "browser_workspace_store") {
    form = "store"
    persistence = "disk"
    access = "owner_only"
    concurrency = "single_owner"
    title = "IndexedDB workspace and source PDF store"
    statement = "Stores the validated current PolicyDataset and source PDF blobs in the browser database `policygos-next` keyed by the active subject."
    preserves = [ref.invariant("workspace_persistence_is_owner_scoped")]
}

ael.Operation(ref.component("web_client"), "persist_workspace") {
    title = "Persist and restore the browser workspace"
    statement = "Validates datasets before saving, loads and parses stored datasets, stores source PDF blobs, clears workspace data, and clears prior owner data on subject change."
    reads = [ref.component("web_client").state("browser_workspace_store")]
    writes = [ref.component("web_client").state("browser_workspace_store")]
    effects = ["io"]
    preserves = [ref.invariant("workspace_persistence_is_owner_scoped")]
}

ael.Operation(ref.component("web_client"), "call_policygos_api") {
    title = "Call PolicyGOS API with in-memory bearer token"
    statement = "Sends JSON, form-data, and streaming requests to `/api/*`, attaching the in-memory access token only when set and validating response envelopes."
    effects = ["io"]
    preserves = [ref.invariant("workspace_persistence_is_owner_scoped")]
}

# --- Bindings: API Server ---

impl.Bind(ref.component("api_server")) {
    owns = [impl.glob("apps/policygos-openui/server/**")]
    code = [
        impl.symbol("createPolicyApi")
        impl.symbol("readServerConfig")
        impl.symbol("createAuthMiddleware")
        impl.symbol("createAuditWriter")
        impl.symbol("requestOpenUiProgram")
        impl.symbol("createReportMetaProvider")
    ]
}

impl.Bind(ref.component("api_server").state("ocr_concurrency_slots")) {
    code = [impl.symbol("createPolicyApi")]
}

impl.Bind(ref.component("api_server").state("auth_rate_windows")) {
    code = [impl.symbol("createAuthMiddleware")]
}

impl.Bind(ref.component("api_server").operation("load_server_config")) {
    code = [
        impl.symbol("readServerConfig")
        impl.symbol("createReportMetaProvider")
        impl.symbol("assertProviderAllowed")
    ]
    verified_by = [
        impl.symbol("policygos_api::reports_local_only_runtime_state", file = "apps/policygos-openui/server/app.test.ts")
        impl.symbol("policygos_api::fails_closed_when_public_deployment_secrets_are_missing", file = "apps/policygos-openui/server/app.test.ts")
        impl.symbol("policygos_api::blocks_remote_providers_in_local_only_mode", file = "apps/policygos-openui/server/app.test.ts")
        impl.symbol("policygos_api::blocks_explicitly_remote_gemini_processing_in_local_only_mode", file = "apps/policygos-openui/server/app.test.ts")
    ]
}

impl.Bind(ref.component("api_server").operation("authenticate_request")) {
    code = [impl.symbol("createAuthMiddleware")]
    verified_by = [
        impl.symbol("policygos_api::requires_a_named_bearer_token_in_public_deployment", file = "apps/policygos-openui/server/app.test.ts")
    ]
}

impl.Bind(ref.component("api_server").operation("serve_http_api")) {
    code = [
        impl.symbol("createPolicyApi")
        impl.symbol("createAuditWriter")
    ]
    verified_by = [
        impl.symbol("policygos_api::reports_local_only_runtime_state", file = "apps/policygos-openui/server/app.test.ts")
        impl.symbol("policygos_api::rejects_non_pdf_upload_content_before_contacting_ocr", file = "apps/policygos-openui/server/app.test.ts")
        impl.symbol("policygos_api::requires_a_named_bearer_token_in_public_deployment", file = "apps/policygos-openui/server/app.test.ts")
    ]
}

impl.Bind(ref.component("api_server").operation("generate_openui_program")) {
    code = [impl.symbol("requestOpenUiProgram")]
    verified_by = [
        impl.symbol("openui_provider_adapter::requests_bounded_structured_output_from_the_dedicated_model", file = "apps/policygos-openui/server/openui.test.ts")
        impl.symbol("openui_provider_adapter::rejects_an_incomplete_program_inside_valid_json", file = "apps/policygos-openui/server/openui.test.ts")
    ]
}

impl.Bind(ref.invariant("public_deployment_fails_closed")) {
    verified_by = [
        impl.symbol("policygos_api::fails_closed_when_public_deployment_secrets_are_missing", file = "apps/policygos-openui/server/app.test.ts")
        impl.symbol("policygos_api::requires_a_named_bearer_token_in_public_deployment", file = "apps/policygos-openui/server/app.test.ts")
    ]
}

impl.Bind(ref.invariant("remote_providers_blocked_in_local_only")) {
    verified_by = [
        impl.symbol("policygos_api::blocks_remote_providers_in_local_only_mode", file = "apps/policygos-openui/server/app.test.ts")
        impl.symbol("policygos_api::blocks_explicitly_remote_gemini_processing_in_local_only_mode", file = "apps/policygos-openui/server/app.test.ts")
    ]
}

impl.Bind(ref.invariant("invalid_upload_rejected_before_ocr")) {
    verified_by = [
        impl.symbol("policygos_api::rejects_non_pdf_upload_content_before_contacting_ocr", file = "apps/policygos-openui/server/app.test.ts")
    ]
}

impl.Bind(ref.invariant("openui_generation_uses_confirmed_values")) {
    verified_by = [
        impl.symbol("openui_provider_adapter::requests_bounded_structured_output_from_the_dedicated_model", file = "apps/policygos-openui/server/openui.test.ts")
        impl.symbol("openui_provider_adapter::rejects_an_incomplete_program_inside_valid_json", file = "apps/policygos-openui/server/openui.test.ts")
    ]
}

# --- Bindings: Web Client ---

impl.Bind(ref.component("web_client")) {
    owns = [impl.glob("apps/policygos-openui/src/**")]
    code = [
        impl.symbol("App")
        impl.symbol("setAccessToken")
        impl.symbol("savePolicyDataset")
        impl.symbol("ensureWorkspaceOwner")
        impl.symbol("generateOpenUi")
    ]
}

impl.Bind(ref.component("web_client").state("browser_workspace_store")) {
    code = [
        impl.symbol("savePolicyDataset")
        impl.symbol("loadPolicyDataset")
        impl.symbol("saveSourcePdf")
        impl.symbol("ensureWorkspaceOwner")
    ]
}

impl.Bind(ref.component("web_client").operation("persist_workspace")) {
    code = [
        impl.symbol("savePolicyDataset")
        impl.symbol("loadPolicyDataset")
        impl.symbol("clearWorkspace")
        impl.symbol("ensureWorkspaceOwner")
    ]
}

impl.Bind(ref.component("web_client").operation("call_policygos_api")) {
    code = [
        impl.symbol("authorizedFetch")
        impl.symbol("setAccessToken")
        impl.symbol("analyzePdf")
        impl.symbol("extractPolicyDatasetFromOcr")
        impl.symbol("generateOpenUi")
    ]
}
