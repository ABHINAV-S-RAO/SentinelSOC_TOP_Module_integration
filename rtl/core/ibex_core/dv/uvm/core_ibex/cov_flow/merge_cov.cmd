merge -runfile runs.txt -out [pwd]/merged -overwrite -initial_model union_all -message 1
load -run [pwd]/merged
# load -refinement ../cov_flow/waivers/<file>.vRefine
report_metrics -summary -overwrite -out report_summary
report -html -summary -inst -metrics all -out report_html -overwrite -all
