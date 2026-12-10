# Coverage Workflow (`regress.sh` + `gen_cov.sh` + `pull_cov`)

**Accountable:** Vibhu  
**Applies to:** All G6 SoC tests and peripherals (`final_soc_top`)  

This guide covers how to run tests with code coverage on the lab server, export both a **compact text report (`cov_report.txt`)** and **interactive IMC HTML report**, and pull them straight to your laptop.

---

## 1. Run Tests with Coverage (Lab Server)

From the repo root on the lab server:

```csh
source /home/install/imc_cshrc

# Optional: clear stale runs from previous sessions before a fresh merge
rm -rf cov_work/g6 cov_work/g6_merged

# Run specific test IDs from verif/vip_verif/tests.list
bash -c "COV=1 bash verif/vip_verif/regress.sh uart_vip regs irq"

# Or run the full G6 regression
bash -c "COV=1 bash verif/vip_verif/regress.sh"
```

---

## 2. Export Summary + Uncovered Text & HTML Reports (`gen_cov.sh`)

Run [gen_cov.sh](../verif/vip_verif/gen_cov.sh) on the lab server, passing the `final_soc_top` instance name of the block you want detailed uncovered lines for:

```bash
bash verif/vip_verif/gen_cov.sh <instance_name>
```

### Common `final_soc_top` Instance Names

| Block | Instance Name | Command |
|---|---|---|
| UART | `u_apb_uart` (default) | `bash verif/vip_verif/gen_cov.sh u_apb_uart` |
| SPI2 | `u_apb_spi` | `bash verif/vip_verif/gen_cov.sh u_apb_spi` |
| QSPI | `u_apb_qspi` | `bash verif/vip_verif/gen_cov.sh u_apb_qspi` |
| Timer | `u_apb_timer` | `bash verif/vip_verif/gen_cov.sh u_apb_timer` |
| GPIO | `g_gpio.u_apb_gpio` | `bash verif/vip_verif/gen_cov.sh g_gpio.u_apb_gpio` |
| PLIC | `u_plic` | `bash verif/vip_verif/gen_cov.sh u_plic` |
| CLINT | `u_clint` | `bash verif/vip_verif/gen_cov.sh u_clint` |
| Clk/Rst Ctrl | `u_clk_rst_ctrl` | `bash verif/vip_verif/gen_cov.sh u_clk_rst_ctrl` |

### What `gen_cov.sh` Produces
* Merges all runs in `cov_work/g6/` into `cov_work/g6_merged` (`-initial_model union_all`).
* Generates **`cov_report.txt`** containing:
  1. Summary metrics (block, expression, FSM, toggle) for `final_soc_top.<INST>` and all its submodules.
  2. Uncovered detail breakdown (exact missed lines, expressions, and FSM transitions).
* Generates the full **IMC HTML report** (`report_metrics -metrics all -detail`).
* Packages everything into `/tmp/cov_<USER>.tar.gz`.

---

## 3. Pull & View Locally on Your Laptop

### One-Time Setup
Add this helper function to your laptop's `~/.bashrc` (or `~/.zshrc`), replacing `<LAB_SERVER_IP>` and `<default_user>` with your server details, then run `source ~/.bashrc`:

```bash
pull_cov() {
  local user="${1:-<default_user>}"
  local host="${2:-<LAB_SERVER_IP>}"
  mkdir -p ~/cov_html && \
  scp "${user}@${host}:/tmp/cov_${user}.tar.gz" /tmp/ && \
  rm -rf ~/cov_html/* && \
  tar -xzf "/tmp/cov_${user}.tar.gz" -C ~/cov_html && \
  rm -f "/tmp/cov_${user}.tar.gz"
}
```

### Pull, Read Text Report, or Browse HTML
```bash
pull_cov                      # uses your default user/host (or pass: pull_cov <user> <host>)

# View the compact summary + uncovered lines (easy to share or upload for AI analysis)
cat ~/cov_html/cov_report.txt

# Host the interactive IMC HTML report locally
python3 -m http.server 8000 --directory ~/cov_html
# Open http://localhost:8000 in your browser
```

*(Alternatively, launch IMC directly on the lab server with `imc -load cov_work/g6_merged &`.)*
