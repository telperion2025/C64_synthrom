VASM ?= $(PY) tools/asm6502.py
PY ?= python3

.PHONY: all dirs build burn test vice-test similarity m0 clean

all: dirs

build: dirs
	$(VASM) src/kernal/kernal.asm -o build/synth-kernal.bin --labels build/synth-kernal.lbl
	$(VASM) src/basic/basic.asm -o build/synth-basic.bin --labels build/synth-basic.lbl
	$(PY) tools/mkchargen.py src/chargen/font.txt -o build/synth-chargen.bin --labels build/synth-chargen.lbl

# M8 (optional): 16K / 32K images for the C64C's combined ROM socket
burn: build
	$(PY) tools/mkburn.py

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
	$(PY) tests/test_fp.py
	$(PY) tests/test_basic_rom.py
	$(PY) tests/test_iec.py
	$(PY) tests/test_chargen.py
	$(PY) tests/test_petscii.py
	$(PY) tests/test_entries.py
	$(PY) tests/test_tape.py
	$(PY) tests/test_tod.py
	$(PY) tests/test_kbd.py
	$(PY) tests/test_vectors.py
	$(PY) tests/test_boot.py
	$(PY) tests/test_stack.py
	$(PY) tests/test_burn.py
	$(PY) tests/test_opcode_matrix.py
	$(PY) tools/acceptance.py

# Boot the built images in headless VICE (x64sc + xvfb-run) and check the
# screen through the remote monitor. VICE outranks every in-repo check.
vice-test: build
	$(PY) tools/vice_test.py

# Byte-run similarity scan of the built images against reference ROMs that
# live only on this machine (ORACLE: the private dump, or stock images from
# a VICE install). Fails on any shared run of 12+ bytes not reviewed in
# tools/similarity_allow.txt. Run before any public release.
ORACLE ?= roms-oracle
similarity: build
	$(PY) tools/similarity_scan.py build/synth-kernal.bin --refdir $(ORACLE) --labels build/synth-kernal.lbl
	$(PY) tools/similarity_scan.py build/synth-basic.bin --refdir $(ORACLE) --labels build/synth-basic.lbl
	$(PY) tools/similarity_scan.py build/synth-chargen.bin --refdir $(ORACLE) --labels build/synth-chargen.lbl

m0:
	$(PY) tools/contract_probe.py --help

clean:
	rm -rf build/*
