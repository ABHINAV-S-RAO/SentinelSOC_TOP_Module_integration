# rtl/vendor: third-party IP used by the SoC

Exact copies of the files the filelists use from these PULP packages,
taken from the Bender checkouts pinned in `Bender.lock`. Committed so the
repo builds anywhere without running Bender.

| Package | Revision (Bender.lock) | License |
|---|---|---|
| common_cells | 9ca8a7655f741e7dd5736669a20a301325194c28 (v1.39.0) | Solderpad 0.51 |
| tech_cells_generic | 7968dd6e6180df2c644636bc6d2908a49f2190cf (v0.2.13) | Solderpad 0.51 |
| apb | 4821618d652cb2b219483f037395b902771a44dd | Solderpad 0.51 |
| obi | 6a724da5c8d6412b88b6948746e04c1adf39d017 | Solderpad 0.51 |

Layout: `rtl/vendor/<package>/` mirrors the package (`src/`, `include/`).
Include dirs: `+incdir+rtl/vendor/{common_cells,apb,obi}/include`.
Source list: `verif/bender_files.f`.

Do not edit these files. To update a package, change `Bender.yml`, run
`bender update`, and copy the new files over.
