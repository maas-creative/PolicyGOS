[package]
name = "policygos"
edition = "v0.13.3"
version = "0.1.0"

[dependencies]
ael = { path = ".gen/ael" }
packs = { path = ".gen/packs" }

[ael]
packs = ["security"]
ignore = [
    "apps/policygos-openui/vite.config.ts",
    "eslint.config.js",
    "playwright.config.ts",
    "fixtures/**",
    "**/node_modules/**",
    "**/dist/**",
    "**/server-dist/**",
    "**/build/**",
    "**/coverage/**",
    "**/.next/**",
    "output/**",
    "playwright-report/**",
    "test-results/**",
    ".playwright-cli/**",
    "document_ocr_api/venv/**",
    "document_ocr_api/venv312/**",
    "**/__pycache__/**",
]
