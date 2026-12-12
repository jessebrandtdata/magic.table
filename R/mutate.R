#' Record pending formula columns on a magic.table
#'
#' S3 method for [dplyr::mutate()]. Captures the supplied expressions as
#' quosures without evaluating them; translation to Sheets formulas happens
#' at [write_sheet()] / [as_sheet_cells()] time. The captured expressions are
#' the column provenance — the record of how each derived column was computed.
#'
#' As in dplyr, a column name inside an expression stands for the whole
#' column. Row-by-row functions (`sales - cost`) become per-row formulas;
#' whole-column functions (`sum(sales)`, `cumsum(sales)`, `lag(sales)`) become
#' formulas over the column's range, per group when the table is grouped
#' ([group_by()][dplyr::group_by] or `.by`).
#'
#' @param .data A [magic.table].
#' @param ... Named expressions, e.g. `margin = sales - cost`.
#' @param .by Columns to group by for this mutate only, as in
#'   [dplyr::mutate()]. Not allowed on a table that is already grouped.
#'
#' @return The input `magic.table` with one additional recorded mutate op.
#' @export
#' @importFrom dplyr mutate
#' @method mutate magic.table
mutate.magic.table <- function(.data, ..., .by = NULL) {
  quos <- rlang::enquos(...)
  by_quo <- rlang::enquo(.by)
  nms <- names(quos)
  if (length(quos) && (is.null(nms) || any(!nzchar(nms)))) {
    stop("all mutate arguments must be named (e.g. `margin = sales - cost`).",
         call. = FALSE)
  }
  unsupported <- intersect(nms, c(".keep", ".before", ".after"))
  if (length(unsupported)) {
    stop("mutate() on a magic.table does not support ",
         paste0("`", unsupported, "`", collapse = ", "), ".", call. = FALSE)
  }
  if (length(quos) == 0L) return(.data)
  by <- NULL
  if (!rlang::quo_is_null(by_quo)) {
    if (length(.current_groups(.data))) {
      stop("can't use `.by` on a grouped magic.table; ungroup() first.",
           call. = FALSE)
    }
    by <- .resolve_by(.data, by_quo)
  }
  .data$ops <- c(.data$ops, list(list(verb = "mutate", cols = quos, by = by)))
  .data
}
