# Lab 3, variant 8: I2C Master (Verilog), Artix-7 xc7a35tcpg236-1
RTL      = rtl/i2c_tx.v rtl/i2c_rx.v rtl/i2c_master.v
TB       = tb/tb_i2c_master.v
XDC      = constr/i2c_master.xdc
CELLS   ?= /usr/share/yosys/xilinx/cells_sim.v
CHIPDB  ?= xc7a35tcpg236-1.bin
SEED    ?= 1

.PHONY: sim gate synth pnr seeds

# Functional simulation (RTL)
sim:
	@mkdir -p build
	iverilog -g2001 -Wall -Wno-timescale -o build/sim.vvp $(RTL) $(TB)
	cd build && vvp -n sim.vvp

# Synthesis for Xilinx 7-series
synth:
	@mkdir -p build reports
	yosys -q -p "read_verilog $(RTL); synth_xilinx -family xc7 -top i2c_master -flatten; check -assert; tee -o reports/utilization.txt stat; write_json build/i2c_master.json; write_verilog -noattr build/netlist.v"

# The same testbench on the synthesized netlist
gate: synth
	@sed 's/#(.CLK_FREQ(50_000_000), .I2C_FREQ(100_000)) //; s/tb_i2c_master.vcd/gate.vcd/' $(TB) > build/tb_gate.v
	iverilog -g2012 -o build/gate.vvp build/tb_gate.v build/netlist.v $(CELLS)
	cd build && vvp -n gate.vvp

# Placement, routing and timing analysis
pnr:
	@mkdir -p reports
	nextpnr-xilinx --chipdb $(CHIPDB) --xdc $(XDC) --json build/i2c_master.json --fasm build/s$(SEED).fasm --freq 50 --seed $(SEED) -q -l reports/pnr_seed$(SEED).log

# Fmax spread over six placement seeds
seeds:
	@for s in 1 2 3 4 5 6; do $(MAKE) -s pnr SEED=$$s 2>/dev/null; echo "seed $$s: $$(grep 'Max frequency' reports/pnr_seed$$s.log | tail -1 | sed 's/.*: //')"; done
