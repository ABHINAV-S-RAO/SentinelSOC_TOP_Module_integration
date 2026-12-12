# Creates build/sim, the git-ignored folder that simulations run from.
# xrun and imc write into the current folder, so this keeps their output out
# of the repo root. The links make root-relative paths (rtl/, verif/) work.
set -e
cd -P "$(dirname "$0")/.."
mkdir -p build/sim/logs regress_logs
for d in rtl verif software regress_logs; do
  ln -sfn "../../$d" "build/sim/$d"
done