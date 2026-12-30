import ael
import ael.ref
import ael.impl

# --- Invariants: Document OCR Service ---

ael.Invariant("source_fetch_rejects_private_networks") {
    category = "security"
    scope = [ref.component("document_ocr_service")]
    title = "Source URL fetching blocks non-public networks"
    statement = "validate_public_url requires http/https, rejects embedded credentials, enforces SOURCE_FETCH_ALLOWED_HOSTS, and rejects any resolved IP address that is not globally routable."
}

ael.Invariant("source_discovery_deduplicates_pdfs") {
    category = "consistency"
    scope = [ref.component("document_ocr_service")]
    title = "Source discovery follows child pages and deduplicates PDF links"
    statement = "Listing-page discovery follows same-page links for at most a bounded number of pages and returns each resolved PDF URL once with a file name."
}

ael.Invariant("ocr_response_contract_stable") {
    category = "consistency"
    scope = [ref.component("document_ocr_service")]
    title = "Document OCR v2 HTTP response shapes stay stable"
    statement = "Repair and asynchronous analysis/job endpoints preserve their documented JSON response fields and status codes."
}

# --- Document OCR Service Component ---

ael.Component("document_ocr_service") {
    runtime = "python_fastapi_service"
    title = "PolicyGOS Document OCR FastAPI service"
    statement = "Serves PDF/image analysis with PyMuPDF-first extraction and OCR fallback, background jobs with TTL/size limits, repair proxy endpoint, trusted-host and token middleware, and opt-in public source discovery."
    implements = [ref.interface("document_ocr_http_api")]
    satisfies = [
        ref.requirement("local_document_ocr_service")
        ref.requirement("authenticated_public_operation")
    ]
    preserves = [
        ref.invariant("source_fetch_rejects_private_networks")
        ref.invariant("source_discovery_deduplicates_pdfs")
        ref.invariant("ocr_response_contract_stable")
    ]
    forbids = [
        ael.Forbid(ref.component("api_server")) {
            per = [ref.decision("ocr_protocol_behind_adapter")]
            reason = "The Python OCR service is an independent HTTP service and must not import Node server modules."
        }
        ael.Forbid(ref.component("web_client")) {
            reason = "OCR service code must not depend on browser application modules."
        }
        ael.Forbid(ref.component("reportmeta")) {
            reason = "Extraction providers live on the Node side and are not imported by OCR Python modules."
        }
        ael.Forbid(ref.component("policy_schema")) {
            reason = "OCR output uses its own backend schema rather than the PolicyDataset package."
        }
        ael.Forbid(ref.component("openui_library")) {
            reason = "OCR service has no UI rendering responsibility."
        }
        ael.Forbid(ref.component("document_ocr_adapter")) {
            per = [ref.decision("ocr_protocol_behind_adapter")]
            reason = "The TypeScript adapter consumes this service over HTTP; Python must not import the adapter."
        }
        ael.Forbid(ref.component("project_scripts")) {
            reason = "Runtime OCR service must not depend on fixture or evaluation scripts."
        }
    ]
}

ael.Operation(ref.component("document_ocr_service"), "analyze_document") {
    title = "Analyze uploaded document synchronously or asynchronously"
    statement = "Saves uploads to temporary files, runs PyMuPDF/OCR extraction, formats JSON/markdown/html/csv output, and tracks asynchronous job state with progress and cleanup."
    effects = ["io", "allocates"]
    post = [
        "Temporary upload files are removed in finally blocks after sync or background job completion."
        "Async analysis returns a pending job_id that transitions to completed or failed."
    ]
    preserves = [ref.invariant("ocr_response_contract_stable")]
}

ael.Operation(ref.component("document_ocr_service"), "fetch_public_source") {
    title = "Discover or fetch public policy PDF sources"
    statement = "Validates public HTTP(S) URLs, rejects private/reserved address resolutions and unallowlisted hosts, follows redirects with a bound, discovers linked PDFs, and returns fetched PDF bytes."
    effects = ["io"]
    pre = [
        "SOURCE_FETCH_ENABLED is truthy for HTTP routes."
        "SOURCE_FETCH_ALLOWED_HOSTS contains the target host when source fetching is used."
    ]
    post = [
        "Non-global IP destinations and embedded URL credentials are rejected with HTTP 400 before connecting."
        "Listed source PDF candidates are unique and preserve resolved file names."
    ]
    errors = {
        Http400 = "Malformed URL, credentials present, unresolvable host, or private/reserved destination."
        Http403 = "Host is not in SOURCE_FETCH_ALLOWED_HOSTS."
        Http502 = "Listing page fetch failed or redirect chain exceeded four hops."
    }
    preserves = [
        ref.invariant("source_fetch_rejects_private_networks")
        ref.invariant("source_discovery_deduplicates_pdfs")
    ]
}

ael.Operation(ref.component("document_ocr_service"), "run_repair") {
    title = "Normalize OCR rows through the repair endpoint"
    statement = "Accepts a RepairRequest, invokes the configured repair runner, and returns a RepairResponse with normalized rows, notes, raw response, and error field."
    effects = ["io"]
    preserves = [ref.invariant("ocr_response_contract_stable")]
}

ael.Operation(ref.component("document_ocr_service"), "enforce_access_token") {
    title = "Enforce internal OCR bearer token and public startup checks"
    statement = "Requires OCR_API_TOKEN at least 32 characters in public deployment and compares the Authorization bearer header in constant time for all routes except health and ready."
    post = [
        "Unauthorized requests receive HTTP 401 with WWW-Authenticate Bearer realm PolicyGOS OCR."
    ]
    preserves = [ref.invariant("ocr_response_contract_stable")]
}

# --- Bindings ---

impl.Bind(ref.component("document_ocr_service")) {
    owns = [
        impl.glob("document_ocr_api/*.py")
        impl.glob("document_ocr_api/services/**/*.py")
    ]
    code = [
        impl.symbol("require_internal_token", file = "document_ocr_api/main.py")
        impl.symbol("JobService", file = "document_ocr_api/services/jobs_service.py")
        impl.symbol("validate_public_url", file = "document_ocr_api/services/source_service.py")
        impl.symbol("get_backend_capabilities", file = "document_ocr_api/document_backend.py")
    ]
}

impl.Bind(ref.component("document_ocr_service").operation("analyze_document")) {
    code = [
        impl.symbol("analyze_document_sync", file = "document_ocr_api/services/analysis_service.py")
        impl.symbol("submit_async_analysis", file = "document_ocr_api/services/analysis_service.py")
        impl.symbol("process_job_background", file = "document_ocr_api/services/analysis_service.py")
    ]
    verified_by = [
        impl.symbol("test_async_analyze_and_jobs_routes_keep_existing_contract", file = "document_ocr_api/tests/test_service_boundaries.py")
    ]
}

impl.Bind(ref.component("document_ocr_service").operation("fetch_public_source")) {
    code = [
        impl.symbol("validate_public_url", file = "document_ocr_api/services/source_service.py")
        impl.symbol("get_public_url", file = "document_ocr_api/services/source_service.py")
        impl.symbol("discover_source", file = "document_ocr_api/services/source_service.py")
        impl.symbol("fetch_source_pdf", file = "document_ocr_api/services/source_service.py")
    ]
    verified_by = [
        impl.symbol("test_discover_source_follows_child_pages_and_dedupes", file = "document_ocr_api/tests/test_service_boundaries.py")
        impl.symbol("test_discover_source_raises_502_when_listing_fetch_fails", file = "document_ocr_api/tests/test_service_boundaries.py")
        impl.symbol("test_fetch_source_pdf_returns_filename_content_and_media_type", file = "document_ocr_api/tests/test_service_boundaries.py")
        impl.symbol("test_source_fetch_rejects_private_network", file = "document_ocr_api/tests/test_service_boundaries.py")
    ]
}

impl.Bind(ref.component("document_ocr_service").operation("run_repair")) {
    code = [impl.symbol("run_opencode_repair", file = "document_ocr_api/services/repair_service.py")]
    verified_by = [
        impl.symbol("test_repair_endpoint_preserves_response_shape", file = "document_ocr_api/tests/test_service_boundaries.py")
    ]
}

impl.Bind(ref.component("document_ocr_service").operation("enforce_access_token")) {
    code = [impl.symbol("require_internal_token", file = "document_ocr_api/main.py")]
}

impl.Bind(ref.invariant("source_fetch_rejects_private_networks")) {
    verified_by = [
        impl.symbol("test_source_fetch_rejects_private_network", file = "document_ocr_api/tests/test_service_boundaries.py")
    ]
}

impl.Bind(ref.invariant("source_discovery_deduplicates_pdfs")) {
    verified_by = [
        impl.symbol("test_discover_source_follows_child_pages_and_dedupes", file = "document_ocr_api/tests/test_service_boundaries.py")
    ]
}

impl.Bind(ref.invariant("ocr_response_contract_stable")) {
    verified_by = [
        impl.symbol("test_repair_endpoint_preserves_response_shape", file = "document_ocr_api/tests/test_service_boundaries.py")
        impl.symbol("test_async_analyze_and_jobs_routes_keep_existing_contract", file = "document_ocr_api/tests/test_service_boundaries.py")
    ]
}
