merge -runfile runs.txt -out [pwd]/merged -overwrite -initial_model union_all -message 1
load -run [pwd]/merged

if {[file tail [pwd]] eq "cov_dut"} {
  if {[file exists ../cov_flow/waivers/sentinel_waivers.tcl]} {
    source ../cov_flow/waivers/sentinel_waivers.tcl
  }
  foreach vref [glob -nocomplain ../cov_flow/waivers/*.vRefine] {
    load -refinement $vref
  }
  # Recursive (cumulative) and local code coverage text summaries for ibex_core
  report -summary -inst ibex_core -metrics all -all -cumulative on -local off -grading covered -out report_summary_cumulative.txt
  report -summary -inst ibex_core -metrics all -all -cumulative off -local on -grading covered -out report_summary_local.txt
  report -summary -type * -metrics all -all -grading covered -out report_by_module.txt
  catch { report -summary -inst ibex_core* -metrics all -all -cumulative on -local off -grading covered -out report_children_cumulative.txt }
  # Detailed HTML with exclusion comments for sign-off (5.9)
  report_metrics -out report_metrics_html -overwrite -title IBEX_CORE -detail -metrics all -kind aggregate -source on -exclComments -all
}

# Functional coverage (covergroup) text summary (4.14 / 5.8)
report -summary -type -all -metrics covergroup -source off -out report_cg.txt

report_metrics -summary -overwrite -out report_summary
report -html -summary -inst -metrics all -out report_html -overwrite -all
