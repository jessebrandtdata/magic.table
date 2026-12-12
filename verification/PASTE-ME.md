# Verify: do the formulas actually work?

Same `head(mtcars)` demo — literal data plus derived columns recorded as lazy
`mutate()`s (row-by-row, whole-column, per `cyl` group, running down the rows)
and a `left_join()` lookup into a second sheet, with an `Average` summary row —
materialized to real spreadsheet formulas **offline** by this package (no API,
no auth, no token). Two artifacts, three ways to check.

## Artifact 1 — `demo-formulas.xlsx` (real embedded formulas)

Written by `write_excel()`, the token-free Excel backend (openxlsx underneath).
Two sheets: `Engines` (the lookup table) and `Demo`.

- **Excel / LibreOffice:** just **open the file**. Formulas recalculate on open.
- **Google Sheets:** New sheet → **File ▸ Import ▸ Upload** `demo-formulas.xlsx` ▸
  *Replace spreadsheet* (or *Insert new sheet*). The `=...` cells arrive as live
  formulas and Sheets computes them.

## Artifact 2 — `demo-paste.tsv` (copy-paste route)

- **Google Sheets / Excel:** open a blank sheet → click cell **A1** → paste
  (Ctrl/Cmd-V). Tab-separated cells split into columns; `=...` cells become live
  formulas. Paste target **must be A1** — refs (`B2`, `C2`, …) assume the block
  starts there. (Excel: if it lands in one column, Data ▸ Text to Columns ▸ Tab.)
  The `engine` column looks up the `Engines` sheet, which the paste does not
  bring along, so it shows `#REF!` here; the `.xlsx` carries both sheets.

## What you should see (compare the computed cells to these)

Computed by running the same dplyr pipeline on the plain data frame:

| car | power_to_weight | mpg_vs_avg | hp_share_in_cyl | car_in_cyl | running_wt | mpg_change | engine |
|---|---|---|---|---|---|---|---|
| Mazda RX4 | 41.9847 | 1.0244 | 0.2529 | 1 | 2.620 | #N/A | six |
| Mazda RX4 Wag | 38.2609 | 1.0244 | 0.2529 | 2 | 5.495 | 0.0 | six |
| Datsun 710 | 40.0862 | 1.1122 | 1.0000 | 1 | 7.815 | 1.8 | four |
| Hornet 4 Drive | 34.2146 | 1.0439 | 0.2529 | 3 | 11.030 | -1.4 | six |
| Hornet Sportabout | 50.8721 | 0.9122 | 1.0000 | 1 | 14.470 | -2.7 | eight |
| Valiant | 30.3468 | 0.8829 | 0.2414 | 4 | 17.930 | -0.6 | six |

`mpg_change` is `NA` in R on the first row (`lag()` has nothing above it); the
sheet shows `#N/A`.

`Average` row → mpg **20.5**, hp **117.1667**, wt **2.9883**, cyl **6**  (mean(mpg) = 20.5).

## Dialect notes (from `R/dialect.R` and `R/dialect-columns.R`)

- A column name stands for the whole column, as in dplyr. Row-by-row functions
  become per-row formulas; whole-column functions (`sum mean min max median sd
  var prod n`, `cumsum cummean cummin cummax`, `lag lead row_number min_rank`)
  become formulas over the column's range, and under `group_by()` their
  `SUMIFS`-family forms. A lookup (`left_join()`) is `INDEX(...MATCH(...,0))`.
- Operands are defensively parenthesized (`=(C2)/(D2)`) — noisy but correct.
- Where the sheet can differ from R:
  - Grouped criteria use the `*IFS` functions, which compare text without
    regard to case and treat `*`, `?` and a leading `<`, `>` or `=` in a group
    value as patterns: groups `"a"` and `"A"` are one group in the sheet, two
    in R. A missing (blank) group value does not match itself.
  - Aggregates skip blank cells, as with `na.rm = TRUE`; R without it gives NA.
  - A lookup of a blank cell in the other sheet returns 0, not a missing value.

## The narrated walkthrough

`magic-table-demo.qmd` is the runnable, user-facing walkthrough that *generates*
these two artifacts. Render
the full document with `quarto render verification/magic-table-demo.qmd`
(needs the package installed), or just regenerate the artifacts with
`Rscript verification/make-demo.R`.
