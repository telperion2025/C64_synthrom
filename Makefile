VASM ?= $(PY) tools/asm6502.py
PY ?= python3

.PHONY: all dirs build test vice-test m0 clean

all: dirs

build: dirs
	$(VASM) src/kernal/kernal.asm -o build/synth-kernal.bin
	$(VASM) src/basic/basic.asm -o build/synth-basic.bin

setup:
	git config core.hooksPath hooks

build-check:
	@if command -v $(VASM) >/dev/null 2>&1; then $(MAKE) build; else echo "vasm not found; skipping assemble check"; fi

dirs:
	mkdir -p src/kernal src/basic src/chargen build

test: build-check
	$(PY) tests/test_tools.py
	$(PY) tests/test_kernal_layout.py
	$(PY) tests/test_m2_data.py
	$(PY) tests/test_basic_line.py
	$(PY) tests/test_basic_expr.py
	$(PY) tests/test_basic_run.py
	$(PY) tests/test_basic_prog.py
	$(PY) tests/test_fp_funcs.py
	$(PY) tests/test_iec.py
	$(PY) tests/test_iec_lines.py
	$(PY) tests/test_tape.py
	$(PY) tests/test_tod.py
	$(PY) tests/test_kbd.py
	$(PY) tests/test_vectors.py
	$(PY) tests/test_boot.py
	$(PY) tests/test_opcode_matrix.py
	$(PY) tools/acceptance.py

# Boot the built images in headless VICE (x64sc + xvfb-run) and check the
# screen through the remote monitor. VICE outranks every in-repo check.
vice-test: build
	$(PY) tools/vice_test.py

m0:
	$(PY) tools/contract_probe.py --help

clean:
	rm -rf build/*
