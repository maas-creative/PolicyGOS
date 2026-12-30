import ael
import ael.ref
import ael.impl

# --- Invariants: Policy Dataset Schema ---

ael.Invariant("dataset_version_fails_closed") {
    category = "safety"
    scope = [ref.component("policy_schema")]
    title = "Unsupported PolicyDataset versions fail closed"
    statement = "Migration and validation accept only `policy-dataset-v1`; missing or unknown schemaVersion values raise an error instead of coercing data."
}

ael.Invariant("confirmed_values_require_evidence") {
    category = "safety"
    scope = [ref.component("policy_schema")]
    title = "Confirmed and corrected metric values require evidence"
    statement = "Neither the schema nor review transitions allow a metric value to become confirmed or corrected without at least one evidence ID."
}

ael.Invariant("review_history_preserves_before_after") {
    category = "consistency"
    scope = [ref.component("policy_schema")]
    title = "Review history is appended with before and after snapshots"
    statement = "Each confirm, correct, reject, or restore transition appends a ReviewEvent carrying actor, before, and after values while retaining prior history."
}

# --- Invariants: OpenUI Library ---

ael.Invariant("openui_allowlist_only") {
    category = "security"
    scope = [ref.component("openui_library")]
    title = "Only allowlisted OpenUI components are registered"
    statement = "The OpenUI library registers exactly the ten PolicyGOS components and rejects programs that reference unknown components or unresolved IDs."
}

ael.Invariant("openui_rejects_incomplete_program") {
    category = "safety"
    scope = [ref.component("openui_library")]
    title = "Incomplete or unresolved OpenUI programs are rejected"
    statement = "Response validation succeeds only when parsing reports no errors and, once streaming ends, no incomplete or unresolved references remain."
}

# --- Invariants: OCR Adapter ---

ael.Invariant("ocr_upload_validated_before_network") {
    category = "safety"
    scope = [ref.component("document_ocr_adapter")]
    title = "Uploads are validated before any OCR request"
    statement = "File extension, MIME type, and PDF magic bytes are checked before the adapter contacts the OCR backend."
}

ael.Invariant("ocr_backend_identity_fails_closed") {
    category = "safety"
    scope = [ref.component("document_ocr_adapter")]
    title = "Adapter verifies the expected OCR backend identity"
    statement = "The adapter calls `/health` and `/formats` and rejects any endpoint whose version, primary engine, availability flags, or formats do not match the PolicyGOS Document OCR API."
}

ael.Invariant("ocr_normalization_preserves_provenance") {
    category = "consistency"
    scope = [ref.component("document_ocr_adapter")]
    title = "OCR normalization preserves pages, blocks, tables, and coordinates"
    statement = "Normalized OCR documents retain page numbers, block bounding boxes, table geometry, rows, and extraction mode from backend output."
}

# --- Invariants: ReportMeta ---

ael.Invariant("reportmeta_output_validated_and_grounded") {
    category = "safety"
    scope = [ref.component("reportmeta")]
    title = "Provider output is validated and grounded against OCR"
    statement = "Provider output must pass candidate schema validation, reference repair, exact-quote grounding on the cited OCR page, and document identity checks before it is returned."
}

ael.Invariant("reportmeta_provider_failures_fail_closed") {
    category = "safety"
    scope = [ref.component("reportmeta")]
    title = "Provider refusals and invalid output fail closed"
    statement = "Provider refusals, network errors, malformed JSON, and invalid structured output throw ReportMetaError instead of yielding an empty or partial success."
}

# --- Shared Policy Schema ---

ael.Component("policy_schema") {
    runtime = "shared_ts_library"
    title = "PolicyDataset v1 schema and review domain"
    statement = "Defines the versioned PolicyDataset contract, reference integrity checks, JSON Schema export, fixture builder, and auditable metric review transitions."
    implements = [ref.interface("policy_dataset_v1")]
    satisfies = [ref.requirement("evidence_grounded_policy_dataset")]
    preserves = [
        ref.invariant("dataset_version_fails_closed")
        ref.invariant("confirmed_values_require_evidence")
        ref.invariant("review_history_preserves_before_after")
    ]
    uses = [
        ael.Use(ref.component("zod_lib")) {
            purpose = "Declares runtime schemas and converts the dataset schema to JSON Schema."
        }
    ]
    forbids = [
        ael.Forbid(ref.component("api_server")) {
            per = [ref.decision("pure_policy_schema_leaf")]
            reason = "The shared schema must never import server configuration, environment, or HTTP handlers."
        }
        ael.Forbid(ref.component("web_client")) {
            per = [ref.decision("pure_policy_schema_leaf")]
            reason = "The shared schema must stay independent of browser UI components and storage."
        }
        ael.Forbid(ref.component("reportmeta")) {
            per = [ref.decision("pure_policy_schema_leaf")]
            reason = "The schema leaf cannot depend on extraction providers or network code."
        }
        ael.Forbid(ref.component("document_ocr_adapter")) {
            per = [ref.decision("pure_policy_schema_leaf")]
            reason = "PolicyDataset definitions stay independent of OCR transport schemas."
        }
        ael.Forbid(ref.component("openui_library")) {
            per = [ref.decision("pure_policy_schema_leaf")]
            reason = "The schema leaf must not depend on React or OpenUI rendering."
        }
        ael.Forbid(ref.component("document_ocr_service")) {
            per = [ref.decision("pure_policy_schema_leaf")]
            reason = "The TypeScript schema package cannot import the Python OCR service."
        }
        ael.Forbid(ref.component("project_scripts")) {
            per = [ref.decision("pure_policy_schema_leaf")]
            reason = "Shared runtime types must never depend on CLI evaluation or fixture scripts."
        }
        ael.Forbid(ref.component("react_ui")) {
            per = [ref.decision("pure_policy_schema_leaf")]
            reason = "The domain schema is shared with Node and scripts and must not pull React."
        }
        ael.Forbid(ref.component("node_runtime")) {
            per = [ref.decision("pure_policy_schema_leaf")]
            reason = "The domain schema is bundled into browsers and must stay free of Node built-ins."
        }
    ]
}

ael.Operation(ref.component("policy_schema"), "parse_dataset") {
    title = "Validate, migrate, and describe PolicyDataset"
    statement = "Parses untrusted values as PolicyDataset v1, rejects unsupported versions, and exports the matching JSON Schema."
    effects = { forbids = ["io", "blocking"] }
    post = [
        "Returns a PolicyDataset whose references and review targets satisfy schema invariants."
        "Throws on unsupported or missing schemaVersion values."
    ]
    errors = {
        InvalidDataset = "Raised by Zod or migration checks when the version, references, or evidence-bound status is invalid."
    }
    preserves = [
        ref.invariant("dataset_version_fails_closed")
        ref.invariant("confirmed_values_require_evidence")
    ]
}

ael.Operation(ref.component("policy_schema"), "review_metric_value") {
    title = "Apply an auditable metric review transition"
    statement = "Confirms, corrects, rejects, or restores a metric value and appends a before/after ReviewEvent while updating matching review items."
    effects = { forbids = ["io"] }
    pre = [
        "The target metric value ID exists in the dataset."
        "A non-empty actor is supplied for every transition."
    ]
    post = [
        "Review history contains the new event appended after prior events."
        "Confirmed and corrected values retain at least one evidence ID."
    ]
    errors = {
        UnknownMetricValue = "Thrown when no metric value matches the supplied ID."
        MissingEvidence = "Thrown when confirm or correct targets a value without evidence."
        MissingActor = "Thrown when the actor trims to an empty string."
    }
    preserves = [
        ref.invariant("confirmed_values_require_evidence")
        ref.invariant("review_history_preserves_before_after")
    ]
}

# --- Shared OpenUI Library ---

ael.Component("openui_library") {
    runtime = "shared_ts_react_library"
    title = "Allowlisted PolicyGOS OpenUI library"
    statement = "Registers the ten evidence-bound OpenUI components, validates generated programs, filters actions, and renders only validated programs inside a dataset provider."
    implements = [ref.interface("policy_openui_dsl")]
    satisfies = [ref.requirement("browser_review_and_explanation")]
    preserves = [
        ref.invariant("openui_allowlist_only")
        ref.invariant("openui_rejects_incomplete_program")
    ]
    uses = [
        ael.Use(ref.component("policy_schema")) {
            purpose = "Binds rendered components and the dataset provider to the PolicyDataset type."
        }
        ael.Use(ref.component("react_ui")) {
            purpose = "Defines React components and OpenUI library/parser/renderer primitives."
        }
        ael.Use(ref.component("zod_lib")) {
            purpose = "Validates allowlisted action payload types."
        }
    ]
    forbids = [
        ael.Forbid(ref.component("api_server")) {
            per = [ref.decision("allowlisted_openui_library")]
            reason = "The reusable UI library must never depend on server configuration or handlers."
        }
        ael.Forbid(ref.component("web_client")) {
            per = [ref.decision("allowlisted_openui_library")]
            reason = "The library is consumed by the app shell and must not import back into it."
        }
        ael.Forbid(ref.component("reportmeta")) {
            reason = "Rendering components must stay independent of extraction providers and network code."
        }
        ael.Forbid(ref.component("document_ocr_adapter")) {
            reason = "OpenUI components do not perform OCR transport."
        }
        ael.Forbid(ref.component("document_ocr_service")) {
            reason = "Browser UI code cannot import the Python OCR service."
        }
        ael.Forbid(ref.component("project_scripts")) {
            reason = "The library must not import evaluation or fixture scripts."
        }
        ael.Forbid(ref.component("node_runtime")) {
            reason = "The library is bundled for browsers and must not use Node built-ins."
        }
    ]
}

ael.Operation(ref.component("openui_library"), "validate_program") {
    title = "Validate an OpenUI response against the allowlist"
    statement = "Parses a generated OpenUI program with the allowlisted library schema and rejects errors, incomplete programs, or unresolved references."
    effects = { forbids = ["io"] }
    post = [
        "Returns valid only when parsing reports no errors and the completed program has no unresolved references."
    ]
    preserves = [
        ref.invariant("openui_allowlist_only")
        ref.invariant("openui_rejects_incomplete_program")
    ]
}

ael.Operation(ref.component("openui_library"), "render_safe_program") {
    title = "Render a validated OpenUI program safely"
    statement = "Validates the response before mounting the OpenUI renderer and forwards only allowlisted user actions."
    effects = { forbids = ["io"] }
    preserves = [ref.invariant("openui_allowlist_only")]
}

# --- OCR Adapter ---

ael.Component("document_ocr_adapter") {
    runtime = "shared_ts_library"
    title = "Document OCR backend adapter"
    statement = "Validates PDF uploads, verifies the PolicyGOS OCR backend identity, calls sync/async endpoints with cancellation and retries, and normalizes responses into reportmeta-ocr-input-v1."
    implements = [ref.interface("normalized_ocr_document_v1")]
    preserves = [
        ref.invariant("ocr_upload_validated_before_network")
        ref.invariant("ocr_backend_identity_fails_closed")
        ref.invariant("ocr_normalization_preserves_provenance")
    ]
    uses = [
        ael.Use(ref.component("zod_lib")) {
            purpose = "Validates backend health, formats, job, and OCR document payloads."
        }
    ]
    forbids = [
        ael.Forbid(ref.component("api_server")) {
            per = [ref.decision("ocr_protocol_behind_adapter")]
            reason = "The protocol adapter must not depend on server configuration or HTTP handlers."
        }
        ael.Forbid(ref.component("web_client")) {
            per = [ref.decision("ocr_protocol_behind_adapter")]
            reason = "The adapter is consumed by the browser and server and must not import the app shell."
        }
        ael.Forbid(ref.component("reportmeta")) {
            per = [ref.decision("ocr_protocol_behind_adapter")]
            reason = "ReportMeta consumes normalized contracts; the adapter must not depend on extraction."
        }
        ael.Forbid(ref.component("openui_library")) {
            reason = "OCR protocol code is independent of rendering components."
        }
        ael.Forbid(ref.component("policy_schema")) {
            reason = "OCR normalization is an upstream leaf and must not depend on the policy dataset schema."
        }
        ael.Forbid(ref.component("document_ocr_service")) {
            per = [ref.decision("ocr_protocol_behind_adapter")]
            reason = "The TypeScript adapter talks to OCR over HTTP and must not import Python service code."
        }
        ael.Forbid(ref.component("project_scripts")) {
            reason = "Runtime adapter must not depend on CLI scripts."
        }
        ael.Forbid(ref.component("react_ui")) {
            reason = "The adapter is usable from Node and browsers without React."
        }
    ]
}

ael.Operation(ref.component("document_ocr_adapter"), "analyze_sync") {
    title = "Validate and submit a PDF to the OCR backend"
    statement = "Checks the upload, verifies backend identity, posts the file to `/analyze?output_format=json`, and returns a normalized OCR document or an OcrAdapterError."
    effects = ["io"]
    pre = [
        "Upload has a .pdf file name, application/pdf MIME type, and %PDF- magic bytes."
    ]
    post = [
        "Invalid uploads fail before any network request."
        "Mismatched backends fail with code wrong_backend before analysis."
    ]
    errors = {
        invalid_file = "Upload fails extension, MIME, or magic-byte checks."
        wrong_backend = "Health or formats do not match the expected PolicyGOS OCR backend."
        invalid_response = "Backend response does not match the expected analysis schema."
        backend = "Backend returned HTTP failure or analysis reported success=false."
        network = "Transport failure after retries."
        timeout = "Asynchronous job polling exceeded the configured timeout."
    }
    preserves = [
        ref.invariant("ocr_upload_validated_before_network")
        ref.invariant("ocr_backend_identity_fails_closed")
        ref.invariant("ocr_normalization_preserves_provenance")
    ]
}

ael.Operation(ref.component("document_ocr_adapter"), "normalize_document") {
    title = "Normalize raw OCR output"
    statement = "Transforms backend OCR JSON into the normalized document schema while preserving page numbers, blocks, tables, cells, and coordinates."
    effects = { forbids = ["io"] }
    preserves = [ref.invariant("ocr_normalization_preserves_provenance")]
}

# --- ReportMeta Extraction ---

ael.Component("reportmeta") {
    runtime = "shared_ts_library"
    title = "ReportMeta grounded extraction service"
    statement = "Builds the extraction prompt, calls a pluggable structured-output provider, repairs candidate references, validates the dataset, and deterministically grounds evidence against supplied OCR pages."
    implements = [ref.interface("reportmeta_extraction")]
    satisfies = [ref.requirement("evidence_grounded_policy_dataset")]
    preserves = [
        ref.invariant("reportmeta_output_validated_and_grounded")
        ref.invariant("reportmeta_provider_failures_fail_closed")
    ]
    uses = [
        ael.Use(ref.component("policy_schema")) {
            purpose = "Validates candidate PolicyDataset output and exports its JSON Schema to the provider."
        }
        ael.Use(ref.component("document_ocr_adapter")) {
            purpose = "Consumes the NormalizedOcrDocument type for exact-quote and coordinate grounding."
        }
        ael.Use(ref.component("zod_lib")) {
            purpose = "Validates provider-specific structured output payloads."
        }
    ]
    forbids = [
        ael.Forbid(ref.component("api_server")) {
            per = [ref.decision("deterministic_grounding_after_provider")]
            reason = "Extraction providers and grounding must not depend on HTTP server configuration or handlers."
        }
        ael.Forbid(ref.component("web_client")) {
            per = [ref.constraint("browser_never_holds_server_secrets")]
            reason = "Server-side model provider code must never be imported into browser bundles."
        }
        ael.Forbid(ref.component("openui_library")) {
            reason = "Extraction is independent of OpenUI rendering and components."
        }
        ael.Forbid(ref.component("document_ocr_service")) {
            reason = "ReportMeta receives normalized OCR documents and must not import the Python service."
        }
        ael.Forbid(ref.component("project_scripts")) {
            reason = "Runtime extraction must not depend on evaluation scripts."
        }
    ]
}

ael.Operation(ref.component("reportmeta"), "extract_policy_dataset") {
    title = "Extract and ground a PolicyDataset from OCR documents"
    statement = "Invokes the configured ReportMetaProvider, repairs dangling evidence references, validates references, enforces supplied document identities, and grounds all evidence to OCR page text and geometry."
    effects = ["io", "allocates"]
    pre = [
        "At least one OCR document with a supplied documentId is provided."
        "The provider satisfies the ReportMetaProvider interface."
    ]
    post = [
        "Returned dataset preserves every supplied document identity and cites only exact OCR page quotations."
        "Evidence bounding boxes and table locations are derived from OCR data, not provider output."
        "Provider refusals, malformed JSON, network errors, and invalid structured output throw ReportMetaError."
    ]
    errors = {
        invalid_request = "No documents were supplied."
        provider_network = "Provider request failed at the transport layer."
        provider_response = "Provider returned non-2xx, non-JSON, or invalid JSON content."
        provider_refusal = "Provider refused the extraction request."
        schema_validation = "Candidate output failed schema, reference, identity, or exact-quote grounding checks."
    }
    preserves = [
        ref.invariant("reportmeta_output_validated_and_grounded")
        ref.invariant("reportmeta_provider_failures_fail_closed")
    ]
}

# --- Bindings: Policy Schema ---

impl.Bind(ref.component("policy_schema")) {
    owns = [impl.glob("packages/policy-schema/src/**")]
    code = [
        impl.symbol("POLICY_DATASET_SCHEMA_VERSION")
        impl.symbol("policyDatasetSchema")
        impl.symbol("reviewMetricValue")
        impl.symbol("parsePolicyDataset")
    ]
}

impl.Bind(ref.component("policy_schema").operation("parse_dataset")) {
    code = [
        impl.symbol("parsePolicyDataset")
        impl.symbol("migratePolicyDataset")
        impl.symbol("policyDatasetJsonSchema")
    ]
    verified_by = [
        impl.symbol("policydataset_v1::accepts_a_valid_fixture", file = "packages/policy-schema/src/schema.test.ts")
        impl.symbol("policydataset_v1::exports_json_schema_from_the_same_zod_schema", file = "packages/policy-schema/src/schema.test.ts")
        impl.symbol("policydataset_v1::fails_closed_for_unsupported_versions", file = "packages/policy-schema/src/schema.test.ts")
    ]
}

impl.Bind(ref.component("policy_schema").operation("review_metric_value")) {
    code = [impl.symbol("reviewMetricValue")]
    verified_by = [
        impl.symbol("metric_review_transitions::confirms_a_value_and_records_an_auditable_event", file = "packages/policy-schema/src/review.test.ts")
        impl.symbol("metric_review_transitions::corrects_a_value_without_losing_the_extracted_value", file = "packages/policy-schema/src/review.test.ts")
        impl.symbol("metric_review_transitions::restores_the_value_from_review_history", file = "packages/policy-schema/src/review.test.ts")
        impl.symbol("metric_review_transitions::does_not_confirm_a_value_without_evidence", file = "packages/policy-schema/src/review.test.ts")
    ]
}

impl.Bind(ref.invariant("dataset_version_fails_closed")) {
    verified_by = [
        impl.symbol("policydataset_v1::fails_closed_for_unsupported_versions", file = "packages/policy-schema/src/schema.test.ts")
    ]
}

impl.Bind(ref.invariant("confirmed_values_require_evidence")) {
    verified_by = [
        impl.symbol("metric_review_transitions::does_not_confirm_a_value_without_evidence", file = "packages/policy-schema/src/review.test.ts")
    ]
}

impl.Bind(ref.invariant("review_history_preserves_before_after")) {
    verified_by = [
        impl.symbol("metric_review_transitions::confirms_a_value_and_records_an_auditable_event", file = "packages/policy-schema/src/review.test.ts")
        impl.symbol("metric_review_transitions::corrects_a_value_without_losing_the_extracted_value", file = "packages/policy-schema/src/review.test.ts")
        impl.symbol("metric_review_transitions::restores_the_value_from_review_history", file = "packages/policy-schema/src/review.test.ts")
    ]
}

# --- Bindings: OpenUI Library ---

impl.Bind(ref.component("openui_library")) {
    owns = [impl.glob("packages/policy-openui-library/src/**")]
    code = [
        impl.symbol("policyOpenUiLibrary")
        impl.symbol("validatePolicyOpenUiResponse")
        impl.symbol("SafePolicyRenderer")
        impl.symbol("parseAllowedPolicyAction")
    ]
}

impl.Bind(ref.component("openui_library").operation("validate_program")) {
    code = [
        impl.symbol("validatePolicyOpenUiResponse")
        impl.symbol("policyOpenUiLibrary")
    ]
    verified_by = [
        impl.symbol("policygos_openui_library::contains_only_the_allowlisted_project_components", file = "packages/policy-openui-library/src/library.test.ts")
        impl.symbol("policygos_openui_library::accepts_a_valid_id_bound_response", file = "packages/policy-openui-library/src/library.test.ts")
        impl.symbol("policygos_openui_library::rejects_unknown_components_even_though_openui_parser_is_permissive", file = "packages/policy-openui-library/src/library.test.ts")
        impl.symbol("policygos_openui_library::rejects_unresolved_references_after_streaming_completes", file = "packages/policy-openui-library/src/library.test.ts")
    ]
}

impl.Bind(ref.component("openui_library").operation("render_safe_program")) {
    code = [
        impl.symbol("SafePolicyRenderer")
        impl.symbol("parseAllowedPolicyAction")
    ]
}

impl.Bind(ref.invariant("openui_allowlist_only")) {
    verified_by = [
        impl.symbol("policygos_openui_library::contains_only_the_allowlisted_project_components", file = "packages/policy-openui-library/src/library.test.ts")
        impl.symbol("policygos_openui_library::rejects_unknown_components_even_though_openui_parser_is_permissive", file = "packages/policy-openui-library/src/library.test.ts")
    ]
}

impl.Bind(ref.invariant("openui_rejects_incomplete_program")) {
    verified_by = [
        impl.symbol("policygos_openui_library::accepts_a_valid_id_bound_response", file = "packages/policy-openui-library/src/library.test.ts")
        impl.symbol("policygos_openui_library::rejects_unresolved_references_after_streaming_completes", file = "packages/policy-openui-library/src/library.test.ts")
    ]
}

# --- Bindings: OCR Adapter ---

impl.Bind(ref.component("document_ocr_adapter")) {
    owns = [impl.glob("services/document-ocr-adapter/src/**")]
    code = [
        impl.symbol("OcrBackendClient")
        impl.symbol("validatePdfUpload")
        impl.symbol("normalizeOcrDocument")
        impl.symbol("OcrAdapterError")
    ]
}

impl.Bind(ref.component("document_ocr_adapter").operation("analyze_sync")) {
    code = [
        impl.symbol("OcrBackendClient::analyzeSync")
        impl.symbol("validatePdfUpload")
    ]
    verified_by = [
        impl.symbol("pdf_validation::checks_extension_mime_and_magic_bytes", file = "services/document-ocr-adapter/src/adapter.test.ts")
        impl.symbol("ocr_backend_identity::does_not_contact_the_backend_for_an_invalid_upload", file = "services/document-ocr-adapter/src/adapter.test.ts")
        impl.symbol("ocr_backend_identity::fails_closed_when_the_endpoint_is_not_the_expected_backend", file = "services/document-ocr-adapter/src/adapter.test.ts")
    ]
}

impl.Bind(ref.component("document_ocr_adapter").operation("normalize_document")) {
    code = [
        impl.symbol("normalizeOcrDocument")
        impl.symbol("parseBackendResult")
    ]
    verified_by = [
        impl.symbol("ocr_normalization::preserves_pages_blocks_tables_and_coordinates", file = "services/document-ocr-adapter/src/adapter.test.ts")
    ]
}

impl.Bind(ref.invariant("ocr_upload_validated_before_network")) {
    verified_by = [
        impl.symbol("pdf_validation::checks_extension_mime_and_magic_bytes", file = "services/document-ocr-adapter/src/adapter.test.ts")
        impl.symbol("ocr_backend_identity::does_not_contact_the_backend_for_an_invalid_upload", file = "services/document-ocr-adapter/src/adapter.test.ts")
    ]
}

impl.Bind(ref.invariant("ocr_backend_identity_fails_closed")) {
    verified_by = [
        impl.symbol("ocr_backend_identity::fails_closed_when_the_endpoint_is_not_the_expected_backend", file = "services/document-ocr-adapter/src/adapter.test.ts")
    ]
}

impl.Bind(ref.invariant("ocr_normalization_preserves_provenance")) {
    verified_by = [
        impl.symbol("ocr_normalization::preserves_pages_blocks_tables_and_coordinates", file = "services/document-ocr-adapter/src/adapter.test.ts")
    ]
}

# --- Bindings: ReportMeta ---

impl.Bind(ref.component("reportmeta")) {
    owns = [impl.glob("services/reportmeta/src/**")]
    code = [
        impl.symbol("extractPolicyDataset")
        impl.symbol("groundPolicyDataset")
        impl.symbol("ReportMetaError")
        impl.symbol("OpenAiStructuredOutputProvider")
        impl.symbol("GeminiStructuredOutputProvider")
        impl.symbol("OllamaStructuredOutputProvider")
    ]
}

impl.Bind(ref.component("reportmeta").operation("extract_policy_dataset")) {
    code = [
        impl.symbol("extractPolicyDataset")
        impl.symbol("groundPolicyDataset")
        impl.symbol("repairCandidateReferences")
    ]
    verified_by = [
        impl.symbol("reportmeta_extraction::validates_provider_output_and_records_execution_metadata", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("reportmeta_extraction::derives_evidence_coordinates_and_table_location_from_ocr_not_provider_output", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("reportmeta_extraction::accepts_and_preserves_multiple_supplied_document_identities", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("reportmeta_extraction::does_not_treat_invalid_structured_output_as_success", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("reportmeta_extraction::repairs_a_dangling_metric_evidence_reference_from_the_quoted_value", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("reportmeta_extraction::rejects_provider_output_that_changes_the_supplied_document_identity", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("reportmeta_extraction::isolates_untrusted_ocr_text_in_the_prompt", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("openai_provider::fails_closed_on_a_refusal", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("openai_provider::accepts_structured_output_returned_in_a_local_model_reasoning_field", file = "services/reportmeta/src/extract.test.ts")
    ]
}

impl.Bind(ref.invariant("reportmeta_output_validated_and_grounded")) {
    verified_by = [
        impl.symbol("reportmeta_extraction::validates_provider_output_and_records_execution_metadata", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("reportmeta_extraction::derives_evidence_coordinates_and_table_location_from_ocr_not_provider_output", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("reportmeta_extraction::rejects_provider_output_that_changes_the_supplied_document_identity", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("reportmeta_extraction::repairs_a_dangling_metric_evidence_reference_from_the_quoted_value", file = "services/reportmeta/src/extract.test.ts")
    ]
}

impl.Bind(ref.invariant("reportmeta_provider_failures_fail_closed")) {
    verified_by = [
        impl.symbol("reportmeta_extraction::does_not_treat_invalid_structured_output_as_success", file = "services/reportmeta/src/extract.test.ts")
        impl.symbol("openai_provider::fails_closed_on_a_refusal", file = "services/reportmeta/src/extract.test.ts")
    ]
}
