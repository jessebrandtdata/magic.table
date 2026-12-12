#' Column provenance of a magic.table
#'
#' Returns, for each column the table will have, whether it is an original
#' (`"source"`) column, one `"computed"` by a recorded
#' [mutate()][dplyr::mutate], or one `"joined"` in by
#' [left_join()][dplyr::left_join], and the expression that defines it (for a
#' joined column, the equivalent `y$col[match(key, y$key)]`). This is
#' *derived* on demand from the table's data and recorded ops; no provenance
#' state is stored separately.
#'
#' Columns appear in their final order: original columns first, then any new
#' computed columns in the order they were recorded. Overwriting an existing
#' column (e.g. `mutate(sales = sales * 2)`) keeps its position but marks it
#' `"computed"` with the latest expression.
#'
#' @param x A [magic.table].
#'
#' @return A tibble with columns `column` (character), `origin`
#'   (`"source"`/`"computed"`/`"joined"`), and `expr` (the deparsed defining
#'   expression, `NA` for source columns).
#'
#' @examples
#' magic.table(data.frame(sales = c(10, 20), cost = c(4, 8))) |>
#'   dplyr::mutate(margin = sales - cost) |>
#'   provenance()
#'
#' @export
provenance <- function(x) {
  if (!inherits(x, "magic.table")) {
    stop("`x` must be a magic.table.", call. = FALSE)
  }
  cols     <- names(x$data)
  origin   <- rep("source", length(cols))
  expr_chr <- rep(NA_character_, length(cols))

  for (op in x$ops) {
    if (op$verb == "join") {
      sheet <- deparse(as.symbol(op$lookup$sheet))
      for (nm in op$cols) {
        cols     <- c(cols, nm)
        origin   <- c(origin, "joined")
        expr_chr <- c(expr_chr, paste0(
          sheet, "$", deparse(as.symbol(nm)), "[match(",
          deparse(as.symbol(op$x_key)), ", ", sheet, "$",
          deparse(as.symbol(op$y_key)), ")]"))
      }
      next
    }
    if (op$verb != "mutate") next  # group_by records no column
    for (nm in names(op$cols)) {
      e <- rlang::quo_get_expr(op$cols[[nm]])
      e_str <- paste(deparse(e), collapse = " ")
      idx <- match(nm, cols)
      if (is.na(idx)) {
        cols     <- c(cols, nm)
        origin   <- c(origin, "computed")
        expr_chr <- c(expr_chr, e_str)
      } else {
        origin[idx]   <- "computed"
        expr_chr[idx] <- e_str
      }
    }
  }

  tibble::tibble(column = cols, origin = origin, expr = expr_chr)
}
