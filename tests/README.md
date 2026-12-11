# tests/

- `test_tools.py` — pure-Python unit tests for the `tools/` harness (no VICE needed):
  `python3 tests/test_tools.py` or `make test`.
- `corpus.tsv.example` — manifest format for the M0 contract probe and the M6
  acceptance campaign. Columns: `name`, `type` (prg/tap/d64), `file` (relative to
  `--corpus-dir`), `run_seconds`.

Acceptance corpus scripts (M6) land here as runnable programs plus their golden traces.
