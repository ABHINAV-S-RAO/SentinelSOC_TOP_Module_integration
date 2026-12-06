-sv -timescale 1ns/1ps
+incdir+rtl/core/ibex_core/vendor/lowrisc_ip/dv/sv/dv_utils
+incdir+rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl
+incdir+rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl
+incdir+rtl/vendor/common_cells/include
+incdir+rtl/vendor/apb/include
+incdir+rtl/vendor/obi/include

# Bender deps
-f verif/bender_files.f

# OBI wrappers (DIFT)
rtl/obi_wrapper/dift_obi/dift_tag_sram_shim.sv
rtl/obi_wrapper/dift_obi/dift_obi_ctrl.sv

# TB LAST
verif/tb/dift_obi_ctrl_tb.sv
