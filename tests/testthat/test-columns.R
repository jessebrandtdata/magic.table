# Whole-column translation: aggregates, running aggregates, offsets, ranks,
# with and without group_by().

cells <- function(mt, col) as.character(as_sheet_cells(mt)[[col]])

df <- data.frame(region = c("E", "W", "E", "W"),
                 sales  = c(10, 20, 30, 40))

test_that("an aggregate becomes a function of the column's data range", {
  mt <- magic.table(df) |>
    dplyr::mutate(share = sales / sum(sales),
                  avg = mean(sales), lo = min(sales), hi = max(sales, na.rm = TRUE),
                  mid = median(sales), s = sd(sales), v = var(sales),
                  p = prod(sales), rows = n())
  expect_equal(cells(mt, "share")[1:2],
               c("=(B2)/(SUM($B$2:$B$5))", "=(B3)/(SUM($B$2:$B$5))"))
  expect_equal(cells(mt, "avg")[1], "=AVERAGE($B$2:$B$5)")
  expect_equal(cells(mt, "lo")[1], "=MIN($B$2:$B$5)")
  expect_equal(cells(mt, "hi")[1], "=MAX($B$2:$B$5)")
  expect_equal(cells(mt, "mid")[1], "=MEDIAN($B$2:$B$5)")
  expect_equal(cells(mt, "s")[1], "=STDEV($B$2:$B$5)")
  expect_equal(cells(mt, "v")[1], "=VAR($B$2:$B$5)")
  expect_equal(cells(mt, "p")[1], "=PRODUCT($B$2:$B$5)")
  expect_equal(cells(mt, "rows")[1], "=ROWS($A$2:$A$5)")
})

test_that("ranges follow start_row", {
  mt <- magic.table(df) |> dplyr::mutate(t = sum(sales))
  expect_equal(as.character(as_sheet_cells(mt, start_row = 3)$t[1]),
               "=SUM($B$4:$B$7)")
})

test_that("an aggregate needs a single column name", {
  expect_error(cells(magic.table(df) |> dplyr::mutate(t = sum(sales * 2)), "t"),
               "`sum\\(\\)` needs a column name, got `sales \\* 2`")
  expect_error(cells(magic.table(df) |> dplyr::mutate(t = max(sales, region)), "t"),
               "for a row-by-row max use pmax")
})

test_that("an aggregate can use a column computed earlier", {
  mt <- magic.table(df) |>
    dplyr::mutate(double = sales * 2) |>
    dplyr::mutate(t = sum(double))
  expect_equal(cells(mt, "t")[1], "=SUM($C$2:$C$5)")
})

test_that("running aggregates end at the current row", {
  mt <- magic.table(df) |>
    dplyr::mutate(cs = cumsum(sales), cm = cummean(sales),
                  lo = cummin(sales), hi = cummax(sales))
  expect_equal(cells(mt, "cs"), c("=SUM($B$2:$B2)", "=SUM($B$2:$B3)",
                                  "=SUM($B$2:$B4)", "=SUM($B$2:$B5)"))
  expect_equal(cells(mt, "cm")[2], "=AVERAGE($B$2:$B3)")
  expect_equal(cells(mt, "lo")[2], "=MIN($B$2:$B3)")
  expect_equal(cells(mt, "hi")[2], "=MAX($B$2:$B3)")
})

test_that("lag and lead point at the neighbouring row, NA() past the edge", {
  mt <- magic.table(df) |>
    dplyr::mutate(prev = lag(sales), nxt = lead(sales),
                  prev2 = lag(sales, 2), prev0 = lag(sales, default = 0),
                  grow = sales - lag(sales))
  expect_equal(cells(mt, "prev"), c("=NA()", "=B2", "=B3", "=B4"))
  expect_equal(cells(mt, "nxt"),  c("=B3", "=B4", "=B5", "=NA()"))
  expect_equal(cells(mt, "prev2"), c("=NA()", "=NA()", "=B2", "=B3"))
  expect_equal(cells(mt, "prev0")[1:2], c("=0", "=B2"))
  expect_equal(cells(mt, "grow")[2], "=(B3)-(B2)")
})

test_that("lag shifts an expression, not only a column", {
  mt <- magic.table(df) |> dplyr::mutate(p = lag(sales * 2))
  expect_equal(cells(mt, "p")[2], "=(B2)*(2)")
})

test_that("row_number and min_rank", {
  mt <- magic.table(df) |>
    dplyr::mutate(i = row_number(), r = min_rank(sales))
  expect_equal(cells(mt, "i"), c("=ROWS($A$2:$A2)", "=ROWS($A$2:$A3)",
                                 "=ROWS($A$2:$A4)", "=ROWS($A$2:$A5)"))
  expect_equal(cells(mt, "r")[1], "=RANK(B2,$B$2:$B$5,1)")
})

test_that("group_by turns aggregates into their SUMIFS-family forms", {
  mt <- magic.table(df) |>
    dplyr::group_by(region) |>
    dplyr::mutate(share = sales / sum(sales), avg = mean(sales),
                  lo = min(sales), hi = max(sales), k = n())
  expect_equal(cells(mt, "share")[1], "=(B2)/(SUMIFS($B$2:$B$5,$A$2:$A$5,A2))")
  expect_equal(cells(mt, "avg")[3], "=AVERAGEIFS($B$2:$B$5,$A$2:$A$5,A4)")
  expect_equal(cells(mt, "lo")[1], "=MINIFS($B$2:$B$5,$A$2:$A$5,A2)")
  expect_equal(cells(mt, "hi")[1], "=MAXIFS($B$2:$B$5,$A$2:$A$5,A2)")
  expect_equal(cells(mt, "k")[1], "=COUNTIFS($A$2:$A$5,A2)")
})

test_that("grouped running aggregates, positions and ranks", {
  mt <- magic.table(df) |>
    dplyr::group_by(region) |>
    dplyr::mutate(cs = cumsum(sales), i = row_number(), r = min_rank(sales))
  expect_equal(cells(mt, "cs")[3], "=SUMIFS($B$2:$B4,$A$2:$A4,A4)")
  expect_equal(cells(mt, "i")[3], "=COUNTIFS($A$2:$A4,A4)")
  expect_equal(cells(mt, "r")[3],
               "=COUNTIFS($A$2:$A$5,A4,$B$2:$B$5,\"<\"&B4)+1")
})

test_that("grouped lag stays inside the group", {
  mt <- magic.table(df) |>
    dplyr::group_by(region) |>
    dplyr::mutate(prev = lag(sales))
  expect_equal(cells(mt, "prev"), c("=NA()", "=NA()", "=B2", "=B3"))
})

test_that("grouping by two columns adds a criterion per column", {
  d <- data.frame(a = c("x", "x"), b = c("p", "q"), v = c(1, 2))
  mt <- magic.table(d) |> dplyr::group_by(a, b) |> dplyr::mutate(t = sum(v))
  expect_equal(cells(mt, "t")[1], "=SUMIFS($C$2:$C$3,$A$2:$A$3,A2,$B$2:$B$3,B2)")
})

test_that("aggregates without a grouped form refuse when grouped", {
  mt <- magic.table(df) |> dplyr::group_by(region) |>
    dplyr::mutate(m = median(sales))
  expect_error(as_sheet_cells(mt), "`median\\(\\)` has no grouped spreadsheet formula")
})

test_that("grouped lag needs grouping values known in R", {
  mt <- magic.table(df) |>
    dplyr::mutate(big = sales > 15) |>
    dplyr::group_by(big) |>
    dplyr::mutate(prev = lag(sales), t = sum(sales))
  expect_error(as_sheet_cells(mt), "grouping column\\(s\\) `big` are formulas")
  ok <- magic.table(df) |>
    dplyr::mutate(big = sales > 15) |>
    dplyr::group_by(big) |>
    dplyr::mutate(t = sum(sales))
  expect_equal(cells(ok, "t")[1], "=SUMIFS($B$2:$B$5,$C$2:$C$5,C2)")
})

test_that("ungroup and mutate(.by = ) behave like dplyr", {
  mt <- magic.table(df) |>
    dplyr::group_by(region) |>
    dplyr::ungroup() |>
    dplyr::mutate(t = sum(sales))
  expect_equal(cells(mt, "t")[1], "=SUM($B$2:$B$5)")

  by <- magic.table(df) |> dplyr::mutate(t = sum(sales), .by = region)
  expect_equal(cells(by, "t")[1], "=SUMIFS($B$2:$B$5,$A$2:$A$5,A2)")
  expect_false(".by" %in% names(as_sheet_cells(by)))
  # .by applies to that mutate only
  after <- by |> dplyr::mutate(u = sum(sales))
  expect_equal(cells(after, "u")[1], "=SUM($B$2:$B$5)")
})

test_that("group_by(.add = TRUE) adds to the groups; group_by needs columns", {
  d <- data.frame(a = c("x", "x"), b = c("p", "q"), v = c(1, 2))
  mt <- magic.table(d) |> dplyr::group_by(a) |> dplyr::group_by(b, .add = TRUE) |>
    dplyr::mutate(t = sum(v))
  expect_equal(cells(mt, "t")[1], "=SUMIFS($C$2:$C$3,$A$2:$A$3,A2,$B$2:$B$3,B2)")
  expect_error(magic.table(d) |> dplyr::group_by(z = v * 2),
               "group_by\\(\\) on a magic.table takes existing columns")
})

test_that("provenance ignores group_by and keeps the computed columns", {
  p <- magic.table(df) |> dplyr::group_by(region) |>
    dplyr::mutate(t = sum(sales)) |> provenance()
  expect_equal(p$column, c("region", "sales", "t"))
  expect_equal(p$expr[3], "sum(sales)")
})
