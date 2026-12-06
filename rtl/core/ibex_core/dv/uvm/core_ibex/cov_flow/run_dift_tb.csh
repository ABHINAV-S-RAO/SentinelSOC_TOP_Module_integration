#!/bin/csh -f
set REPO     = /home/ibexcore/project/SentinelSOC_TOP_Module_integration
setenv PRJ_DIR        $REPO/rtl/core/ibex_core
setenv LOWRISC_IP_DIR $PRJ_DIR/vendor/lowrisc_ip

set CCF      = $PRJ_DIR/dv/uvm/core_ibex/cov_flow/sentinel_cover.ccf
set FILELIST = $PRJ_DIR/dv/uvm/core_ibex/cov_flow/dift_tb.f
set OUT      = $cwd/dift_cov
set DEFS = (-f $PRJ_DIR/dv/uvm/core_ibex/ibex_dv_defines.f -define UVM_REGEX_NO_DPI -uvm -uvmhome CDNS-1.2 -nowarn COVDEF)
set COV      = (-coverage all -covfile $CCF -covdut ibex_core -covworkdir $OUT -covscope coverage -covtest dift_directed)

rm -rf xcelium.d INCA_libs worklib cds.lib hdl.var $OUT
xrun -64bit -sv -licqueue -access +rwc -f $FILELIST -timescale 1ns/1ps -top ibex_core_tb $DEFS $COV -l dift_cov.log
grep -E 'PASSED|FAILED|ALL TESTS' dift_cov.log