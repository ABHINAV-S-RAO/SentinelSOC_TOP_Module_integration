# Prepares gate-level sim inputs (run again after every synthesis).
#  1. SDF: drop scan-enable timing checks (scan_en_i is tied 0 and unbuffered before
#     place and route) and give clock gates zero delay (ideal clocks, as in STA).
#  2. Testbench: derive from pd/gls/gls_soc_tb_fk.sv for the 50 MHz scan netlist.
import os
import re

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
G7 = REPO + "/g7_pd"
if not os.path.isdir(G7 + "/gls/out"):
    os.makedirs(G7 + "/gls/out")

cell = ""
dropped = zeroed = 0
with open(G7 + "/syn/out/final_soc_top_syn.sdf") as src, open(G7 + "/gls/out/gls.sdf", "w") as dst:
    for line in src:
        if "CELLTYPE" in line:
            cell = line
        if "sdlclkp" not in cell and re.search(r"SETUPHOLD \((pos|neg)edge SCE\)", line):
            dropped += 1
            continue
        if "sdlclkp" in cell and "IOPATH CLK GCLK" in line:
            line = "          (IOPATH CLK GCLK (::0.000) (::0.000))\n"
            zeroed += 1
        dst.write(line)
print("SDF: dropped %d SCE checks, zeroed %d clock-gate delays" % (dropped, zeroed))

with open(REPO + "/pd/gls/gls_soc_tb_fk.sv") as f:
    tb = f.read()


def sub(old, new, text):
    assert old in text, "not found in testbench: " + old
    return text.replace(old, new, 1)


tb = sub("always #5 clk_i", "always #10 clk_i", tb)
start = tb.index("final_soc_top u_dut(")
end = tb.index(");", start) + 2
inst = tb[start:end]

# DUT inputs change 1 ns after the clock edge, as real board/macro signals would
wires = []
for port in ["rst_ni", "spi_sdi_i"] + [m + "_" + s + "_i" for m in ("bootrom", "isram", "data")
                                       for s in ("gnt", "rvalid", "rdata", "err")]:
    found = re.search(r"\." + port + r"\((\w+)\)", inst)
    assert found, "port not found: " + port
    width = "[31:0] " if "rdata" in port else "[3:0] " if port == "spi_sdi_i" else ""
    sig = found.group(1)
    wires.append("  wire %s#1 %s_dly = %s;" % (width, sig, sig))
    inst = inst.replace(found.group(0), ".%s(%s_dly)" % (port, sig))
inst = sub(".jtag_tdo_o(jtag_tdo));", ".jtag_tdo_o(jtag_tdo),.test_mode_i(1'b0),.scan_en_i(1'b0));", inst)
tb = tb[:start] + "\n".join(wires).lstrip() + "\n\n  " + inst + tb[end:]

annotate = '  initial $sdf_annotate("../../g7_pd/gls/out/gls.sdf", u_dut, , "logs/g7_sdf.log", "MAXIMUM");\n'
tb = sub("endmodule : gls_soc_tb_fk", annotate + "endmodule : gls_soc_tb_fk", tb)
with open(G7 + "/gls/out/g7_gls_tb.sv", "w") as f:
    f.write(tb)
print("testbench written")

CELLS = "/home/ed25519/project/pdk/sky130_ciel/sky130A/libs.ref/sky130_fd_sc_hd/verilog/sky130_fd_sc_hd.v"
with open(CELLS) as src, open(G7 + "/gls/out/sky130_cells.v", "w") as dst:
    dst.writelines(line for line in src if "SHORT => VPWR" not in line)
print("cell models copied")