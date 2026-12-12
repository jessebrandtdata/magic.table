# Row-by-row translators beyond arithmetic: math, text, conditionals, %in%.

schema <- c(region = "A", sales = "B", cost = "C", name = "D")
w <- function(e) walk_expr(e, schema, row_n = 2L, first_row = 2L, last_row = 5L)

test_that("math functions", {
  expect_equal(w(quote(log(sales))), "LN(B2)")
  expect_equal(w(quote(log(sales, 10))), "LOG(B2,10)")
  expect_equal(w(quote(log(sales, base = 2))), "LOG(B2,2)")
  expect_equal(w(quote(log10(sales))), "LOG10(B2)")
  expect_equal(w(quote(log2(sales))), "LOG(B2,2)")
  expect_equal(w(quote(exp(sales))), "EXP(B2)")
  expect_equal(w(quote(floor(sales))), "INT(B2)")
  expect_equal(w(quote(ceiling(sales))), "CEILING.MATH(B2)")
  expect_equal(w(quote(trunc(sales))), "TRUNC(B2)")
  expect_equal(w(quote(sign(sales))), "SIGN(B2)")
  expect_equal(w(quote(sales %% 3)), "MOD(B2,3)")
  expect_equal(w(quote(sales %/% 3)), "INT((B2)/(3))")
})

test_that("text functions", {
  expect_equal(w(quote(nchar(name))), "LEN(D2)")
  expect_equal(w(quote(toupper(name))), "UPPER(D2)")
  expect_equal(w(quote(tolower(name))), "LOWER(D2)")
  expect_equal(w(quote(substr(name, 2, 4))), "MID(D2,MAX(2,1),MAX(0,(4)-MAX(2,1)+1))")
  expect_equal(w(quote(paste0(region, "-", name))), 'CONCATENATE(A2,"-",D2)')
  expect_equal(w(quote(paste(region, name))), 'CONCATENATE(A2," ",D2)')
  expect_equal(w(quote(paste(region, name, sep = "/"))), 'CONCATENATE(A2,"/",D2)')
  expect_error(w(quote(paste(name, collapse = ","))), "collapse = .* not supported")
})

test_that("conditionals", {
  expect_equal(w(quote(if_else(sales > 1, "hi", "lo"))), 'IF((B2)>(1),"hi","lo")')
  expect_equal(w(quote(case_when(sales > 10 ~ "big", sales > 5 ~ "mid",
                                 .default = "small"))),
               'IF((B2)>(10),"big",IF((B2)>(5),"mid","small"))')
  expect_equal(w(quote(case_when(sales > 10 ~ "big", TRUE ~ "small"))),
               'IF((B2)>(10),"big","small")')
  expect_equal(w(quote(case_when(sales > 10 ~ "big"))), 'IF((B2)>(10),"big",NA())')
  expect_equal(w(quote(coalesce(sales, cost, 0))),
               "IF(OR(ISBLANK(B2),ISNA(B2)),IF(OR(ISBLANK(C2),ISNA(C2)),0,C2),B2)")
  expect_equal(w(quote(between(sales, 1, 9))), "AND((B2)>=(1),(B2)<=(9))")
})

test_that("%in% against values or another column", {
  expect_equal(w(quote(region %in% c("E", "W"))), 'OR((A2)=("E"),(A2)=("W"))')
  expect_equal(w(quote(region %in% "E")), '(A2)=("E")')
  expect_equal(w(rlang::expr(region %in% !!c("E", "W"))), 'OR((A2)=("E"),(A2)=("W"))')
  expect_equal(w(quote(name %in% region)), "(COUNTIF($A$2:$A$5,D2)>0)")
})

test_that("register_sheet_translator(quoted = TRUE) hands over expressions", {
  register_sheet_translator("spread", function(args, ctx) {
    r <- ctx$range(args[[1]])
    paste0("MAX(", r, ")-MIN(", r, ")")
  }, quoted = TRUE)
  on.exit(register_sheet_translator("spread", NULL))
  expect_equal(w(quote(spread(sales))), "MAX($B$2:$B$5)-MIN($B$2:$B$5)")
  expect_error(register_sheet_translator("x", identity, quoted = NA),
               "`quoted` must be a single TRUE or FALSE")
})

test_that("is.na and coalesce catch #N/A as well as blank cells", {
  expect_equal(w(quote(is.na(sales))), "OR(ISBLANK(B2),ISNA(B2))")
  expect_equal(w(quote(coalesce(sales, 0))),
               "IF(OR(ISBLANK(B2),ISNA(B2)),0,B2)")
  df <- data.frame(x = c(1, 2))
  cells <- magic.table(df) |>
    dplyr::mutate(c = coalesce(lag(x), 0)) |>
    as_sheet_cells()
  expect_equal(as.character(cells$c)[1], "=IF(OR(ISBLANK(NA()),ISNA(NA())),0,NA())")
})

test_that("substr clamps start below 1 and an empty range like R", {
  expect_equal(w(quote(substr(name, 0, 2))),
               "MID(D2,MAX(0,1),MAX(0,(2)-MAX(0,1)+1))")
})
