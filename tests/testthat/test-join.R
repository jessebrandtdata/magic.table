# left_join(): lookup columns as INDEX/MATCH into the sheet where `y` was written.

prices_df <- data.frame(sku = c("a", "b", "c"), price = c(3, 5, 7),
                        unit = c("kg", "ea", "ea"))
orders_df <- data.frame(sku = c("b", "a", "z"), qty = c(1, 2, 3))

written_prices <- function(path, sheet = "Prices", start_row = 1L) {
  magic.table(prices_df) |> write_excel(path, sheet = sheet, start_row = start_row)
}

test_that("each column of y becomes an INDEX/MATCH lookup", {
  path <- withr::local_tempfile(fileext = ".xlsx")
  prices <- written_prices(path)
  cells <- magic.table(orders_df) |>
    dplyr::left_join(prices, by = "sku") |>
    as_sheet_cells()
  expect_equal(names(cells), c("sku", "qty", "price", "unit"))
  expect_equal(as.character(cells$price),
    c("=INDEX('Prices'!$B$2:$B$4,MATCH(A2,'Prices'!$A$2:$A$4,0))",
      "=INDEX('Prices'!$B$2:$B$4,MATCH(A3,'Prices'!$A$2:$A$4,0))",
      "=INDEX('Prices'!$B$2:$B$4,MATCH(A4,'Prices'!$A$2:$A$4,0))"))
  expect_equal(as.character(cells$unit)[1],
    "=INDEX('Prices'!$C$2:$C$4,MATCH(A2,'Prices'!$A$2:$A$4,0))")
})

test_that("joined columns feed later mutates; by is inferred and can rename", {
  path <- withr::local_tempfile(fileext = ".xlsx")
  prices <- written_prices(path, sheet = "Price list", start_row = 3L)
  cells <- magic.table(data.frame(code = "a", qty = 2)) |>
    dplyr::left_join(prices, by = c("code" = "sku")) |>
    dplyr::mutate(total = qty * price) |>
    as_sheet_cells()
  expect_equal(as.character(cells$price),
    "=INDEX('Price list'!$B$4:$B$6,MATCH(A2,'Price list'!$A$4:$A$6,0))")
  expect_equal(as.character(cells$total), "=(B2)*(C2)")

  inferred <- magic.table(orders_df) |> dplyr::left_join(prices) |> as_sheet_cells()
  expect_equal(names(inferred), c("sku", "qty", "price", "unit"))
})

test_that("a sheet name with a quote is escaped", {
  path <- withr::local_tempfile(fileext = ".xlsx")
  prices <- written_prices(path, sheet = "Bob's")
  cells <- magic.table(orders_df) |> dplyr::left_join(prices, by = "sku") |>
    as_sheet_cells()
  expect_match(as.character(cells$price)[1], "'Bob''s'!$B$2:$B$4", fixed = TRUE)
})

test_that("provenance shows joined columns as a match() lookup", {
  path <- withr::local_tempfile(fileext = ".xlsx")
  p <- magic.table(orders_df) |>
    dplyr::left_join(written_prices(path), by = "sku") |>
    provenance()
  expect_equal(p$origin, c("source", "source", "joined", "joined"))
  expect_equal(p$expr[3], "Prices$price[match(sku, Prices$sku)]")
})

test_that("left_join refuses what a lookup cannot express", {
  path <- withr::local_tempfile(fileext = ".xlsx")
  prices <- written_prices(path)
  orders <- magic.table(orders_df)
  expect_error(dplyr::left_join(orders, magic.table(prices_df), by = "sku"),
               "must be a magic.table already written")
  expect_error(dplyr::left_join(orders, prices, by = c("sku", "qty")),
               "a lookup takes one key")
  expect_error(dplyr::left_join(orders, prices, by = "sku", suffix = c("a", "b")),
               "takes only `x`, `y` and `by`")
  expect_error(dplyr::left_join(orders, prices, by = c("nope" = "sku")),
               "key column `nope` not found in `x`")
  dup <- magic.table(data.frame(sku = c("a", "a"), price = 1:2)) |>
    write_excel(path, sheet = "Dup")
  expect_error(dplyr::left_join(orders, dup, by = "sku"), "has repeated values")
  clash <- magic.table(data.frame(sku = "b", qty = 9, price = 1))
  expect_error(dplyr::left_join(clash, prices, by = "sku"),
               "`x` and `y` both have `price`")
  computed_key <- magic.table(data.frame(id = 1:2, v = 3:4)) |>
    dplyr::mutate(k = id * 10) |> write_excel(path, sheet = "CK")
  expect_error(dplyr::left_join(magic.table(data.frame(k = 10)), computed_key, by = "k"),
               "must be one of its source columns")
})

test_that("left_join refuses a y changed since it was written", {
  path <- withr::local_tempfile(fileext = ".xlsx")
  prices <- written_prices(path)
  orders <- magic.table(orders_df)
  expect_error(dplyr::left_join(orders, prices |> dplyr::mutate(w = price * 2), by = "sku"),
               "`y` has changed since it was written")
  grown <- prices
  grown$data <- rbind(grown$data, data.frame(sku = "d", price = 9, unit = "ea"))
  expect_error(dplyr::left_join(orders, grown, by = "sku"),
               "`y` has changed since it was written")
  # written again, it joins
  again <- prices |> dplyr::mutate(w = price * 2) |>
    write_excel(path, sheet = "Prices", overwrite = TRUE)
  cells <- dplyr::left_join(orders, again, by = "sku") |> as_sheet_cells()
  expect_true("w" %in% names(cells))
})

test_that("lookups match keys and sheet names regardless of case, as spreadsheets do", {
  path <- withr::local_tempfile(fileext = ".xlsx")
  cased <- magic.table(data.frame(sku = c("a", "A"), price = 1:2)) |>
    write_excel(path, sheet = "Cased")
  expect_error(dplyr::left_join(magic.table(orders_df), cased, by = "sku"),
               "differ only in case")
  prices <- written_prices(path)
  orders <- magic.table(orders_df) |> dplyr::left_join(prices, by = "sku")
  expect_error(write_excel(orders, path, sheet = "PRICES"), "different sheet")
})

test_that("write_excel writes the lookup into the same workbook, other sheet only", {
  path <- withr::local_tempfile(fileext = ".xlsx")
  prices <- written_prices(path)
  orders <- magic.table(orders_df) |> dplyr::left_join(prices, by = "sku")

  expect_error(write_excel(orders, path, sheet = "Prices"), "different sheet")
  other <- withr::local_tempfile(fileext = ".xlsx")
  expect_error(write_excel(orders, other, sheet = "Orders"), "another workbook")

  write_excel(orders, path, sheet = "Orders")
  wb <- openxlsx::loadWorkbook(path)
  expect_equal(names(wb), c("Prices", "Orders"))
  back <- openxlsx::read.xlsx(path, sheet = "Orders", colNames = TRUE)
  expect_equal(names(back), c("sku", "qty", "price", "unit"))
  # The workbook XML stores the formula text with ' escaped as &apos;.
  f <- wb$worksheets[[2]]$sheet_data$f
  f <- gsub("&apos;", "'", gsub("</?f>", "", f[!is.na(f)]), fixed = TRUE)
  expect_equal(f[1], "INDEX('Prices'!$B$2:$B$4,MATCH(A2,'Prices'!$A$2:$A$4,0))")
})

test_that("write_sheet checks the lookup's spreadsheet", {
  prices <- magic.table(prices_df) |>
    write_sheet("SS1", "Prices", .writer = function(...) invisible(NULL))
  orders <- magic.table(orders_df) |> dplyr::left_join(prices, by = "sku")
  noop <- function(...) invisible(NULL)
  expect_error(write_sheet(orders, "SS2", "Orders", .writer = noop), "another workbook")
  expect_error(write_sheet(orders, "SS1", "Prices", .writer = noop), "different sheet")
  expect_silent(write_sheet(orders, "SS1", "Orders", .writer = noop))
})
