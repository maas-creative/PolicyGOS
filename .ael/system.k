import ael
import ael.ref
import ael.impl
import packs.security as security

# --- System Requirements ---

ael.Requirement("evidence_grounded_policy_dataset") {
    title = "Evidence-grounded policy evaluation dataset"
    statement = "Converts OCR text and tables from policy evaluation PDFs into PolicyDataset v1 records whose extracted values stay bound to cited pages and human review events."
}

ael.Requirement("browser_review_and_explanation") {
    title = "Browser review and grounded OpenUI explanation"
    statement = "Lets reviewers inspect extracted values against source PDF pages, confirm or correct them, persist the workspace in the browser, and generate OpenUI explanations only from confirmed data."
}

ael.Requirement("authenticated_public_operation") {
    title = "Authenticated same-origin public operation"
    statement = "Serves the built web app and API from one origin behind named bearer tokens, per-user rate limits, OCR concurrency limits, and metadata-only audit logs."
}

ael.Requirement("local_document_ocr_service") {
    title = "Local document OCR service"
    statement = "Exposes synchronous and asynchronous OCR analysis, job status, repair, and opt-in public source discovery over the Document OCR HTTP API."
}

# --- Hard Constraints ---

ael.Constraint("browser_never_holds_server_secrets") {
    category = "security"
    scope = [
        ref.component("api_server")
        ref.component("web_client")
        ref.component("reportmeta")
    ]
    title = "Secrets stay server-side"
    statement = "Model API keys, provider credentials, and the internal OCR token are read only by the Node server and never imported into browser code, returned by runtime info, or written to audit records."
}

ael.Constraint("workspace_is_browser_local") {
    category = "policy"
    scope = [
        ref.component("web_client")
        ref.component("api_server")
    ]
    title = "Workspace persistence stays in the browser"
    statement = "Uploaded PDFs and reviewed datasets remain in the browser's IndexedDB until cleared; the server keeps requests request-only and writes only audit metadata."
}

ael.Constraint("ocr_source_fetch_opt_in") {
    category = "security"
    scope = [ref.component("document_ocr_service")]
    title = "Source URL fetching is opt-in and public-network only"
    statement = "Remote source discovery is disabled unless SOURCE_FETCH_ENABLED is truthy, requires host allowlisting, and rejects credentials and non-global IP destinations."
}

# --- Named Boundary Interfaces ---

ael.Interface("policy_dataset_v1") {
    mechanism = "format"
    compatibility = "policy-dataset-v1; unsupported schemaVersion values fail closed"
    title = "PolicyDataset v1 JSON contract"
    statement = "Versioned Zod schema, JSON Schema export, reference integrity checks, and review history shared by server, browser, OCR extraction, and evaluation scripts."
    preserves = [
        ref.invariant("dataset_version_fails_closed")
        ref.invariant("confirmed_values_require_evidence")
        ref.invariant("review_history_preserves_before_after")
    ]
}

ael.Interface("normalized_ocr_document_v1") {
    mechanism = "format"
    compatibility = "reportmeta-ocr-input-v1"
    title = "Normalized OCR document contract"
    statement = "Page, block, table, and coordinate schema produced by the OCR adapter and consumed by ReportMeta extraction and the browser client."
    preserves = [ref.invariant("ocr_normalization_preserves_provenance")]
}

ael.Interface("policy_openui_dsl") {
    mechanism = "format"
    compatibility = "allowlisted PolicyGOS OpenUI component library, root PolicySummary"
    title = "Allowlisted PolicyGOS OpenUI DSL"
    statement = "OpenUI program format accepted only when it uses the ten allowlisted components, completes without unresolved references, and binds facts by dataset IDs."
    preserves = [
        ref.invariant("openui_allowlist_only")
        ref.invariant("openui_rejects_incomplete_program")
    ]
}

ael.Interface("reportmeta_extraction") {
    mechanism = "api"
    compatibility = "ReportMetaProvider request/result contract"
    title = "ReportMeta extraction contract"
    statement = "Provider-agnostic structured-output request and validated, grounded PolicyDataset extraction result returned to the API server."
    preserves = [
        ref.invariant("reportmeta_output_validated_and_grounded")
        ref.invariant("reportmeta_provider_failures_fail_closed")
    ]
}

ael.Interface("policygos_http_api") {
    mechanism = "api"
    compatibility = "same-origin /api/* JSON and streaming endpoints"
    title = "PolicyGOS HTTP API"
    statement = "Health, runtime, session, OCR analysis, ReportMeta extraction, and streaming OpenUI generation endpoints served with security headers and authentication in public mode."
    preserves = [
        ref.invariant("public_deployment_fails_closed")
        ref.invariant("remote_providers_blocked_in_local_only")
        ref.invariant("invalid_upload_rejected_before_ocr")
        ref.invariant("openui_generation_uses_confirmed_values")
    ]
}

ael.Interface("document_ocr_http_api") {
    mechanism = "api"
    compatibility = "Document OCR API v2"
    title = "Document OCR HTTP API"
    statement = "FastAPI endpoints for health, formats, synchronous and asynchronous PDF analysis, job lifecycle, repair, and opt-in source discovery."
    preserves = [
        ref.invariant("source_fetch_rejects_private_networks")
        ref.invariant("ocr_response_contract_stable")
    ]
}

# --- External Dependencies ---

ael.Component("zod_lib") {
    external = True
    title = "Zod validation library"
    statement = "Runtime schema validation and JSON Schema generation (`zod`)."
}

ael.Component("react_ui") {
    external = True
    title = "React and OpenUI runtime"
    statement = "Browser and component rendering primitives (`react`, `react-dom`, `@openuidev/react-lang`)."
}

ael.Component("hono_http") {
    external = True
    title = "Hono HTTP runtime"
    statement = "Node HTTP server and middleware framework (`hono`, `@hono/node-server`)."
}

ael.Component("node_runtime") {
    external = True
    title = "Node.js built-in modules"
    statement = "Server-only Node built-ins for hashing, filesystem audit logs, paths, and module URLs."
}

# --- Architectural Decisions ---

ael.Decision("pure_policy_schema_leaf") {
    title = "PolicyDataset v1 lives in a pure shared package"
    statement = "Keep `packages/policy-schema` free of React, HTTP, Node built-ins, OCR, and LLM providers so browser, server, extraction, and evaluation scripts share one validated contract."
    rationale = "A single dependency-free schema prevents client-server drift and keeps browser bundles from pulling server-only modules or secrets."
    motivated_by = [
        ref.constraint("browser_never_holds_server_secrets")
        ref.requirement("evidence_grounded_policy_dataset")
    ]
    governs = [
        ref.component("policy_schema")
        ref.component("web_client")
        ref.component("api_server")
        ref.component("reportmeta")
    ]
    rejected_alternatives = {
        duplicate_browser_and_server_types = "Separate copies drift on review status, evidence references, and version checks."
        embed_schema_in_server = "Browser and scripts would depend on server modules and could pull environment handling into client code."
    }
}

ael.Decision("ocr_protocol_behind_adapter") {
    title = "OCR backend protocol is isolated in a dedicated adapter"
    statement = "Keep upload validation, backend identity checks, retry/streaming transport, and normalized OCR schema in `services/document-ocr-adapter`."
    rationale = "ReportMeta and the web app consume only normalized OCR documents, so backend transport changes do not leak into extraction or UI code."
    motivated_by = [ref.requirement("local_document_ocr_service")]
    governs = [
        ref.component("document_ocr_adapter")
        ref.component("reportmeta")
        ref.component("api_server")
        ref.component("web_client")
    ]
    rejected_alternatives = {
        fetch_ocr_inline_in_reportmeta = "Couples extraction to HTTP transport, retries, and backend identity checks."
        expose_raw_ocr_json_to_browser = "Spreads backend-specific schema across UI and server code."
    }
}

ael.Decision("deterministic_grounding_after_provider") {
    title = "Deterministic grounding after provider generation"
    statement = "Treat model output as an untrusted candidate PolicyDataset; validate references, repair dangling evidence by quoted value, and derive quotes, bounding boxes, and table coordinates from OCR pages."
    rationale = "Citation provenance and coordinates must not depend on model honesty or provider-specific output fields."
    motivated_by = [
        ref.requirement("evidence_grounded_policy_dataset")
        ref.constraint("browser_never_holds_server_secrets")
    ]
    governs = [ref.component("reportmeta")]
    rejected_alternatives = {
        trust_provider_bboxes = "Provider-supplied coordinates can contradict the cited OCR page."
        skip_exact_quote_check = "Unverifiable citations would pass into human review as if grounded."
    }
}

ael.Decision("allowlisted_openui_library") {
    title = "Render OpenUI only through a fixed component allowlist"
    statement = "Expose exactly ten PolicyGOS components, require PolicySummary as root, validate responses with a strict parser, and filter actions through `parseAllowedPolicyAction`."
    rationale = "Generated programs are untrusted model output and must not introduce arbitrary components, HTML, URLs, or mutations."
    motivated_by = [ref.requirement("browser_review_and_explanation")]
    governs = [
        ref.component("openui_library")
        ref.component("web_client")
        ref.component("api_server")
    ]
    rejected_alternatives = {
        permissive_openui_parser = "The upstream parser accepts unknown components and unresolved references during streaming."
        raw_html_explanation = "Untrusted HTML would bypass the evidence-bound component model and CSP posture."
    }
}

ael.Decision("public_deployment_fails_closed") {
    title = "Public deployment fails closed on missing credentials"
    statement = "Require named bearer tokens of at least 32 characters and an OCR token of at least 32 characters in public mode, store the browser token in memory only, and reject remote providers while local-only mode is active."
    rationale = "Prevents anonymous consumption of OCR and model capacity and keeps document content on localhost unless explicitly configured otherwise."
    motivated_by = [
        ref.requirement("authenticated_public_operation")
        ref.constraint("browser_never_holds_server_secrets")
    ]
    governs = [
        ref.component("api_server")
        ref.component("web_client")
    ]
    rejected_alternatives = {
        cookie_session_store = "Adds accounts, password recovery, CSRF tokens, and a session store beyond the current deployment scope."
        shared_basic_auth = "Loses per-user audit attribution and revocation."
        anonymous_public_api = "Allows third parties to consume OCR and model capacity without limit."
    }
}

# --- Security Pack Bindings ---

security.Bind(ref.interface("policygos_http_api")) {
    integrity = "untrusted"
    confidentiality = "internal"
}

security.Bind(ref.component("api_server")) {
    privilege = "internal"
}
