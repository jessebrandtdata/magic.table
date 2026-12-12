#' Group a magic.table for whole-column formulas
#'
#' S3 methods for [dplyr::group_by()] and [dplyr::ungroup()]. Like dplyr, the
#' grouping changes what a whole-column function means in later
#' [mutate()][dplyr::mutate] calls: `sum(sales)` becomes the sum over the
#' current row's group, written as `SUMIFS(...)`. Nothing is evaluated; the
#' grouping is recorded in order with the table's other operations.
#' `mutate(.by = )` groups a single mutate the same way.
#'
#' Grouping takes existing columns, computed ones included. dplyr resolves the
#' selection, so the usual forms work (`group_by(a, b)`, `.add = TRUE`).
#'
#' @param .data,x A [magic.table].
#' @param ... Columns to group by. For `ungroup()`, nothing: it removes every
#'   group.
#' @param .add Single logical. If `TRUE`, add to the existing groups instead
#'   of replacing them.
#'
#' @return The input `magic.table` with the grouping recorded.
#'
#' @examples
#' magic.table(data.frame(region = c("E", "W", "E"), sales = c(1, 2, 3))) |>
#'   dplyr::group_by(region) |>
#'   dplyr::mutate(share = sales / sum(sales)) |>
#'   as_sheet_cells()
#' @name group_by.magic.table
#' @importFrom dplyr group_by
#' @method group_by magic.table
#' @export
group_by.magic.table <- function(.data, ..., .add = FALSE) {
  if (!is.logical(.add) || length(.add) != 1L || is.na(.add)) {
    stop("`.add` must be a single TRUE or FALSE.", call. = FALSE)
  }
  vars <- .resolve_groups(.data, rlang::enquos(...))
  if (.add) vars <- union(.current_groups(.data), vars)
  .data$ops <- c(.data$ops, list(list(verb = "group_by", groups = vars)))
  .data
}

#' @rdname group_by.magic.table
#' @importFrom dplyr ungroup
#' @method ungroup magic.table
#' @export
ungroup.magic.table <- function(x, ...) {
  if (...length()) {
    stop("ungroup() on a magic.table removes every group; it takes no columns.",
         call. = FALSE)
  }
  x$ops <- c(x$ops, list(list(verb = "group_by", groups = character())))
  x
}

# The groups in effect after the recorded ops.
.current_groups <- function(x) {
  groups <- character()
  for (op in x$ops) {
    if (op$verb == "group_by") groups <- op$groups
  }
  groups
}

# Let dplyr resolve a grouping selection against the table's columns: group a
# zero-row stand-in with the same column names and read back group_vars().
.resolve_groups <- function(x, quos) {
  cols <- provenance(x)$column
  proto <- tibble::as_tibble(stats::setNames(
    rep(list(logical()), length(cols)), cols))
  vars <- dplyr::group_vars(dplyr::group_by(proto, !!!quos))
  .check_group_vars(vars, cols)
}

.resolve_by <- function(x, by) {
  cols <- provenance(x)$column
  proto <- tibble::as_tibble(stats::setNames(
    rep(list(logical()), length(cols)), cols))
  vars <- dplyr::group_vars(dplyr::group_by(proto, dplyr::pick(!!by)))
  .check_group_vars(vars, cols)
}

.check_group_vars <- function(vars, cols) {
  if (!all(vars %in% cols)) {
    stop("group_by() on a magic.table takes existing columns; add ",
         paste0("`", setdiff(vars, cols), "`", collapse = ", "),
         " with mutate() first.", call. = FALSE)
  }
  vars
}
