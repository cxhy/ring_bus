SHELL := /bin/bash
TEST ?= all
SEED ?= 1
VCS ?= vcs
VERDI ?= verdi
PLI = $(VERDI_HOME)/share/PLI/VCS/LINUX64
FLAGS := -full64 -sverilog -timescale=1ns/1ps -top tb_top -f verification/dv/example/host.f ../tb_top.sv

.PHONY: sim compile vcd fsdb wave clean
sim vcd fsdb: compile
	@if [[ "$@" != sim ]]; then rm -f build/ring.$@; fi
	@cd build && ./simv +TEST=$(TEST) +ntb_random_seed=$(SEED) $(DUMP) >run.log 2>&1 || { cat run.log; exit 1; }
	@cat build/run.log
	@grep -Fxq "PASS ring_bus TEST=$(TEST)" build/run.log
	@! grep -Eq '^(Error|Fatal|Assertion failed)' build/run.log
	@if [[ "$@" == vcd ]]; then grep -q 's_axi_awvalid' build/ring.vcd && grep -Eq '^#[1-9]' build/ring.vcd; fi
	@if [[ "$@" == fsdb ]]; then test -s build/ring.fsdb; fi

vcd: DUMP = +VCD
vcd: EXTRA = -debug_access+all
fsdb: EXTRA = +define+FSDB -debug_access+all -P "$(PLI)/novas.tab" "$(PLI)/pli.a"

compile:
	@mkdir -p build
	@cd build && ln -sfn ../../../rtl rtl && ln -sfn ../../../verification verification
	@cd build && $(VCS) $(FLAGS) $(EXTRA) -o simv -l compile.log

wave: fsdb
	cd build && $(VERDI) -ssf ring.fsdb

clean:
	rm -rf -- build
