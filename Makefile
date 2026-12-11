VASM ?= vasm6502_oldstyle
PY ?= python3

.PHONY: all dirs test m0 clean

all: dirs

dirs:
	mkdir -p src/kernal src/basic src/chargen build

test:
	$(PY) tests/test_tools.py

m0:
	$(PY) tools/contract_probe.py --help

clean:
	rm -rf build/*
