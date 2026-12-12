#' Look up columns from another written magic.table
#'
#' S3 method for [dplyr::left_join()]. Each column of `y` (other than the key)
#' is added to `x` as a lookup formula into the sheet where `y` was written:
#' `INDEX('Prices'!$B$2:$B$9, MATCH(A2, 'Prices'!$A$2:$A$9, 0))`. As with
#' `left_join()`, a row of `x` with no match gets a missing value: the
#' spreadsheet's `#N/A`.
#'
#' `y` must already be written ([write_excel()] or [write_sheet()]), so its
#' cells have a place the formulas can point to, and `x` must later be written
#' to another sheet of the same workbook or spreadsheet. The key column of
#' `y` must hold unique values, as a lookup returns the first match.
#'
#' @param x A [magic.table].
#' @param y A [magic.table] already written to a sheet.
#' @param by The key: one column name present in both, or a named character
#'   `c("x_col" = "y_col")`. `NULL` (default) uses the one column name the two
#'   tables share.
#' @param ... Not supported; must be empty.
#'
#' @return `x` with the lookup recorded.
#'
#' @examples
#' path <- tempfile(fileext = ".xlsx")
#' prices <- magic.table(data.frame(sku = c("a", "b"), price = c(3, 5))) |>
#'   write_excel(path, sheet = "Prices")
#' magic.table(data.frame(sku = c("b", "a", "b"), qty = c(1, 2, 3))) |>
#'   dplyr::left_join(prices, by = "sku") |>
#'   dplyr::mutate(total = qty * price) |>
#'   as_sheet_cells()
#' @name left_join.magic.table
#' @importFrom dplyr left_join
#' @method left_join magic.table
#' @export
left_join.magic.table <- function(x, y, by = NULL, ...) {
  if (...length()) {
    stop("left_join() on a magic.table takes only `x`, `y` and `by`.",
         call. = FALSE)
  }
  if (!inherits(y, "magic.table") || is.null(y$backend)) {
    stop("`y` must be a magic.table already written with write_excel() or ",
         "write_sheet(), so the lookup formulas have cells to point to.",
         call. = FALSE)
  }
  x_cols <- provenance(x)$column
  y_prov <- provenance(y)
  if (!identical(.written_state(y), y$backend$written)) {
    stop("`y` has changed since it was written, so its sheet no longer holds ",
         "what it describes; write `y` again first.", call. = FALSE)
  }
  y_cols <- y_prov$column

  if (is.null(by)) {
    by <- intersect(x_cols, y_cols)
    if (length(by) != 1L) {
      stop("`by` is needed: `x` and `y` share ", length(by),
           " column names, and a lookup takes exactly one key.", call. = FALSE)
    }
  }
  if (!is.character(by) || length(by) != 1L || is.na(by)) {
    stop("`by` must be a single column name, or `c(\"x_col\" = \"y_col\")`; ",
         "a lookup takes one key.", call. = FALSE)
  }
  x_key <- if (!is.null(names(by)) && nzchar(names(by))) names(by) else unname(by)
  y_key <- unname(by)
  if (!x_key %in% x_cols) {
    stop("key column `", x_key, "` not found in `x`.", call. = FALSE)
  }
  if (!y_key %in% y_cols) {
    stop("key column `", y_key, "` not found in `y`.", call. = FALSE)
  }
  if (y_prov$origin[match(y_key, y_cols)] != "source") {
    stop("key column `", y_key, "` of `y` must be one of its source columns.",
         call. = FALSE)
  }
  keys <- y$data[[y_key]]
  if (!length(keys)) {
    stop("`y` has no rows to look up.", call. = FALSE)
  }
  if (anyDuplicated(keys)) {
    stop("key column `", y_key, "` of `y` has repeated values; a lookup ",
         "returns only the first match.", call. = FALSE)
  }
  if (is.character(keys) && anyDuplicated(tolower(keys))) {
    stop("key column `", y_key, "` of `y` has values that differ only in ",
         "case; spreadsheet lookups ignore case, so they would collide.",
         call. = FALSE)
  }
  added <- setdiff(y_cols, y_key)
  clash <- intersect(added, x_cols)
  if (length(clash)) {
    stop("`x` and `y` both have ", paste0("`", clash, "`", collapse = ", "),
         "; rename one first.", call. = FALSE)
  }

  be <- y$backend
  lookup <- list(
    type = be$type,
    target = if (identical(be$type, "excel")) be$path else be$ss,
    sheet = be$sheet,
    first_row = be$start_row + 1L,
    last_row = be$start_row + nrow(y$data),
    schema = stats::setNames(col_letter(seq_along(y_cols)), y_cols)
  )
  x$ops <- c(x$ops, list(list(verb = "join", x_key = x_key, y_key = y_key,
                              cols = added, lookup = lookup)))
  x
}

# The lookup formula for one joined column at sheet row `row`.
.join_formula <- function(op, col, schema, row) {
  lk <- op$lookup
  prefix <- paste0("'", gsub("'", "''", lk$sheet, fixed = TRUE), "'!")
  range <- function(name) {
    l <- lk$schema[[name]]
    paste0(prefix, "$", l, "$", lk$first_row, ":$", l, "$", lk$last_row)
  }
  paste0("=INDEX(", range(col), ",MATCH(", schema[[op$x_key]], row, ",",
         range(op$y_key), ",0))")
}

# What a writer wrote: the column provenance and the source data. left_join()
# compares a table's current state with this to refuse a `y` changed since.
.written_state <- function(x) {
  list(provenance = provenance(x), data = rlang::hash(x$data))
}

# Writers call this: every lookup must point into the workbook being written,
# at a sheet other than the one being written.
.check_join_targets <- function(x, type, same_target, sheet) {
  for (op in x$ops) {
    if (op$verb != "join") next
    lk <- op$lookup
    if (!identical(lk$type, type) || !same_target(lk$target)) {
      stop("`x` looks up columns in sheet '", lk$sheet, "' of another ",
           "workbook; write it to the workbook that holds '", lk$sheet, "'.",
           call. = FALSE)
    }
    if (identical(tolower(lk$sheet), tolower(sheet))) {
      stop("`x` looks up columns in sheet '", sheet, "'; write it to a ",
           "different sheet.", call. = FALSE)
    }
  }
}
