#!/bin/sh
set -eu

export AEL_NO_DAEMON=1
ael=${AEL_BIN:-ael}

if [ ! -s .ael/kcl.mod ] || [ ! -s .ael/ael.lock ]; then
  echo 'The AEL manifest and lockfile are required.' >&2
  exit 1
fi

if [ "$("$ael" --version)" != 'ael 0.2.0' ]; then
  echo 'Install AEL 0.2.0 or set AEL_BIN to its executable.' >&2
  exit 1
fi

"$ael" check --strict "$@"
pnpm run lint
# PolicyGos workspace packages export built declarations from dist, and the
# existing `pnpm check` script also builds first. Compile before type-check and tests.
pnpm run build
pnpm run type-check
OPENAI_API_KEY= GEMINI_API_KEY= OLLAMA_API_KEY= LLM_API_KEY= LLM_BASE_URL= LOCAL_LLM_KEY= LOCAL_LLM_URL= pnpm test
