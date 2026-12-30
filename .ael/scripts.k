import ael
import ael.ref
import ael.impl

# --- Invariants: Project Scripts ---

ael.Invariant("gold_evaluation_reports_semantic_and_evidence_metrics") {
    category = "consistency"
    scope = [ref.component("project_scripts")]
    title = "Gold evaluation reports exact semantic and evidence metrics"
    statement = "The gold evaluator reports exact-match precision, recall, F1, year/unit checks, and evidence page/quote checks against the walking-skeleton gold fixture."
}

# --- Project Scripts Component ---

ael.Component("project_scripts") {
    runtime = "nodejs_and_python_cli_scripts"
    title = "Evaluation and fixture scripts"
    statement = "Generates the walking-skeleton policy PDF fixture, evaluates extracted datasets against the gold file via node:test, and runs an opt-in real-provider end-to-end check."
    uses = [
        ael.Use(ref.component("policy_schema")) {
            purpose = "Parses extracted datasets with the shared PolicyDataset schema in the gold evaluator."
        }
        ael.Use(ref.component("openui_library")) {
            purpose = "Validates OpenUI responses in the real-provider end-to-end script."
        }
        ael.Use(ref.component("node_runtime")) {
            purpose = "Reads fixture files from disk and locates fixture paths."
        }
    ]
    forbids = [
        ael.Forbid(ref.component("api_server")) {
            reason = "Evaluation and fixture scripts must stay independent of server handlers and config."
        }
        ael.Forbid(ref.component("web_client")) {
            reason = "CLI scripts must not import browser application code."
        }
        ael.Forbid(ref.component("reportmeta")) {
            reason = "The real-provider check exercises HTTP endpoints and must not import extraction internals."
        }
        ael.Forbid(ref.component("document_ocr_adapter")) {
            reason = "Scripts exercise APIs or call local helpers and should not depend on the OCR transport adapter."
        }
        ael.Forbid(ref.component("document_ocr_service")) {
            reason = "Scripts must not import the Python OCR service."
        }
        ael.Forbid(ref.component("react_ui")) {
            reason = "CLI scripts run headless and must not import React rendering."
        }
        ael.Forbid(ref.component("zod_lib")) {
            reason = "Scripts consume exported validation functions rather than depending on Zod directly."
        }
    ]
}

ael.Operation(ref.component("project_scripts"), "evaluate_gold") {
    title = "Evaluate a PolicyDataset against the gold fixture"
    statement = "Computes fact precision/recall/F1 and field, evidence, year, and unit checks for an extracted dataset compared with the walking-skeleton gold JSON."
    effects = { forbids = ["io"] }
    preserves = [ref.invariant("gold_evaluation_reports_semantic_and_evidence_metrics")]
}

# --- Bindings ---

impl.Bind(ref.component("project_scripts")) {
    owns = [
        impl.glob("scripts/evaluate-gold.mjs")
        impl.glob("scripts/real-provider-e2e.mjs")
        impl.glob("scripts/lib/**/*.mjs")
        impl.glob("scripts/*.py")
    ]
    code = [
        impl.symbol("evaluateGold", file = "scripts/lib/evaluate-gold.mjs")
        impl.symbol("create_fixture", file = "scripts/create_policy_fixture.py")
    ]
}

impl.Bind(ref.component("project_scripts").operation("evaluate_gold")) {
    code = [impl.symbol("evaluateGold", file = "scripts/lib/evaluate-gold.mjs")]
    verified_by = [impl.file("scripts/evaluate-gold.test.mjs")]
}

impl.Bind(ref.invariant("gold_evaluation_reports_semantic_and_evidence_metrics")) {
    verified_by = [impl.file("scripts/evaluate-gold.test.mjs")]
}
