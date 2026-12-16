#!/usr/bin/env bash
# Generates src/generated.jl from schema/exponential-core.openapi.json (scripts/generate.py).
# Never edit the generated file: change the generator and run this again.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/generate.py
