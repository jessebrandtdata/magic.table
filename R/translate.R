# Pure AST walker. No I/O, no Sheets calls.
#
# walk_expr(expr, schema, row_n, ...) -> character(1) formula fragment.
#
# - expr:      an unevaluated R expression (typically rlang::quo_get_expr(quosure))
# - schema:    named character vector mapping column-name -> column-letter
#              (e.g. c(sales = "B", cost = "C"))
# - row_n:     1-based sheet row of the current data cell
# - first_row, last_row: sheet rows of the first and last data cell; whole-column
#              translators (sum(), cumsum(), lag(), ...) build their ranges from them
# - groups:    names of the grouping columns in effect (from group_by()), in order
# - group_ids: integer group id per data row, or NULL when the grouping columns'
#              values are not known in R (they are formulas)
walk_expr <- function(expr, schema, row_n, first_row = row_n, last_row = row_n,
                      groups = character(), group_ids = NULL) {
  .walk(expr, .make_ctx(schema, row_n, first_row, last_row, groups, group_ids))
}

# The context a translator receives. Plain fields describe where the current
# cell sits; the function fields are helpers for translators registered with
# `quoted = TRUE`, which receive their arguments as unevaluated expressions.
.make_ctx <- function(schema, row_n, first_row = row_n, last_row = row_n,
                      groups = character(), group_ids = NULL) {
  ctx <- list(schema = schema, row_n = row_n, first_row = first_row,
              last_row = last_row, groups = groups, group_ids = group_ids)

  # Translate `expr` at `row` (default: the current row).
  ctx$cell <- function(expr, row = row_n) {
    .walk(expr, .make_ctx(schema, row, first_row, last_row, groups, group_ids))
  }
  # The column letter for a bare column name; anything else is an error naming
  # the function `what` that needed a column.
  ctx$column <- function(expr, what = "this function") {
    .column_letter(expr, schema, what)
  }
  # The column's data range, `$B$2:$B$9`. With `to`, the running range from the
  # first data row down to row `to`, `$B$2:$B5`.
  ctx$range <- function(expr, to = NULL, what = "this function") {
    l <- .column_letter(expr, schema, what)
    if (is.null(to)) {
      paste0("$", l, "$", first_row, ":$", l, "$", last_row)
    } else {
      paste0("$", l, "$", first_row, ":$", l, to)
    }
  }
  # The criteria arguments of a SUMIFS-family call that keep the current row's
  # group: `$A$2:$A$9,A5` per grouping column. With `to`, running ranges.
  ctx$group_criteria <- function(to = NULL) {
    parts <- vapply(groups, function(g) {
      s <- rlang::sym(g)
      paste0(ctx$range(s, to = to, what = "group_by()"), ",", ctx$cell(s))
    }, character(1))
    paste(parts, collapse = ",")
  }
  # The sheet rows in the current row's group, in order (all rows when
  # ungrouped). Errors when the grouping values are formulas, unknown in R.
  ctx$group_rows <- function(what = "this function") {
    rows <- seq.int(first_row, last_row)
    if (!length(groups)) return(rows)
    if (is.null(group_ids)) {
      stop("`", what, "` needs to know which rows share a group, but the ",
           "grouping column(s) ", paste0("`", groups, "`", collapse = ", "),
           " are formulas; group by source columns instead.", call. = FALSE)
    }
    rows[group_ids == group_ids[row_n - first_row + 1L]]
  }
  ctx
}

.column_letter <- function(expr, schema, what) {
  if (!rlang::is_symbol(expr)) {
    stop("`", what, "` needs a column name, got `",
         paste(deparse(expr), collapse = " "), "`; add it as a column with ",
         "mutate() first.", call. = FALSE)
  }
  name <- as.character(expr)
  idx <- match(name, names(schema))
  if (is.na(idx)) {
    stop("column `", name, "` not found in magic.table; have: ",
         paste(names(schema), collapse = ", "), ".", call. = FALSE)
  }
  schema[[idx]]
}

.walk <- function(expr, ctx) {
  if (rlang::is_symbol(expr)) {
    return(.translate_symbol(expr, ctx))
  }
  if (rlang::is_call(expr)) {
    return(.translate_call(expr, ctx))
  }
  # Anything else is a literal (numeric, logical, character, or NA).
  .translate_literal(expr, ctx)
}

.translate_symbol <- function(sym, ctx) {
  paste0(.column_letter(sym, ctx$schema, "a column reference"), ctx$row_n)
}

.translate_literal <- function(lit, ctx) {
  if (length(lit) != 1L) {
    stop("only scalar literals are supported (got length ", length(lit), ").",
         call. = FALSE)
  }
  if (is.na(lit)) {
    stop("NA literals are not supported; use `is.na(col)` to test for blank cells.",
         call. = FALSE)
  }
  if (is.logical(lit))   return(if (isTRUE(lit)) "TRUE" else "FALSE")
  if (is.numeric(lit))   return(format(lit, scientific = FALSE, trim = TRUE))
  if (is.character(lit)) {
    escaped <- gsub('"', '""', lit, fixed = TRUE)
    return(paste0('"', escaped, '"'))
  }
  stop("unsupported literal type: ", typeof(lit), call. = FALSE)
}

.translate_call <- function(call, ctx) {
  head <- call[[1]]
  if (!rlang::is_symbol(head)) {
    stop("only named function calls are supported (got a complex call head).",
         call. = FALSE)
  }
  name <- as.character(head)
  translator <- the$translators[[name]]
  if (is.null(translator)) {
    stop("no Sheets translator for `", name,
         "`; register one with `register_sheet_translator()`.", call. = FALSE)
  }
  raw <- as.list(call)[-1L]
  if (isTRUE(attr(translator, "quoted"))) {
    return(translator(raw, ctx))
  }
  translator(lapply(raw, .walk, ctx = ctx), ctx)
}
