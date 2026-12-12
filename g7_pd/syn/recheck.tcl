read_db out/final_soc_top_syn.db
read_sdc out/mem_excp.sdc
report_qor                  > rpt/qor_final.rpt
report_timing -max_paths 10 > rpt/timing_final.rpt
exit