# ---- Whole-column translators ---------------------------------------------
# Inside mutate(), a column name stands for the whole column. Row-by-row
# functions (`-`, `round`) work value by value, so the walker translates their
# arguments to the current row's cells. The functions here work on the whole
# column instead, so they are registered `quoted`: they receive the column
# name itself and build a range from it. dbplyr keeps the same kind of list
# for SQL (`SUM(x) OVER (PARTITION BY g)`); here a group_by() turns the
# aggregate into its SUMIFS-family form.

.install_column_translators <- function() {
  quoted <- function(fn) structure(fn, quoted = TRUE)

  # Aggregates: one value per column, or per group.
  the$translators[["sum"]]    <- quoted(.aggregate("sum", "SUM", "SUMIFS"))
  the$translators[["mean"]]   <- quoted(.aggregate("mean", "AVERAGE", "AVERAGEIFS"))
  the$translators[["min"]]    <- quoted(.aggregate("min", "MIN", "MINIFS"))
  the$translators[["max"]]    <- quoted(.aggregate("max", "MAX", "MAXIFS"))
  the$translators[["median"]] <- quoted(.aggregate("median", "MEDIAN"))
  the$translators[["sd"]]     <- quoted(.aggregate("sd", "STDEV"))
  the$translators[["var"]]    <- quoted(.aggregate("var", "VAR"))
  the$translators[["prod"]]   <- quoted(.aggregate("prod", "PRODUCT"))
  the$translators[["n"]]      <- quoted(.n_translator)

  # Running aggregates: from the first data row down to the current one.
  the$translators[["cumsum"]]  <- quoted(.running("cumsum", "SUM", "SUMIFS"))
  the$translators[["cummean"]] <- quoted(.running("cummean", "AVERAGE", "AVERAGEIFS"))
  the$translators[["cummin"]]  <- quoted(.running("cummin", "MIN", "MINIFS"))
  the$translators[["cummax"]]  <- quoted(.running("cummax", "MAX", "MAXIFS"))

  # Offsets and positions.
  the$translators[["lag"]]        <- quoted(.offset("lag", -1L))
  the$translators[["lead"]]       <- quoted(.offset("lead", 1L))
  the$translators[["row_number"]] <- quoted(.row_number)
  the$translators[["min_rank"]]   <- quoted(.min_rank)
}

# The column-valued arguments of a quoted call, with `na.rm` dropped:
# spreadsheet aggregates always skip blank cells.
.drop_na_rm <- function(args) {
  args[rlang::names2(args) != "na.rm"]
}

.one_column <- function(args, name) {
  args <- .drop_na_rm(args)
  if (length(args) != 1L) {
    stop("`", name, "()` translates with one column, got ", length(args),
         " arguments", if (name %in% c("min", "max"))
           paste0("; for a row-by-row ", name, " use p", name, "()"),
         ".", call. = FALSE)
  }
  args[[1]]
}

.no_grouped <- function(name, ctx) {
  if (length(ctx$groups)) {
    stop("`", name, "()` has no grouped spreadsheet formula; ungroup() first.",
         call. = FALSE)
  }
}

.aggregate <- function(name, fn, fn_ifs = NULL) {
  force(name); force(fn); force(fn_ifs)
  function(args, ctx) {
    col <- .one_column(args, name)
    range <- ctx$range(col, what = paste0(name, "()"))
    if (!length(ctx$groups)) return(paste0(fn, "(", range, ")"))
    if (is.null(fn_ifs)) .no_grouped(name, ctx)
    paste0(fn_ifs, "(", range, ",", ctx$group_criteria(), ")")
  }
}

.running <- function(name, fn, fn_ifs) {
  force(name); force(fn); force(fn_ifs)
  function(args, ctx) {
    col <- .one_column(args, name)
    range <- ctx$range(col, to = ctx$row_n, what = paste0(name, "()"))
    if (!length(ctx$groups)) return(paste0(fn, "(", range, ")"))
    paste0(fn_ifs, "(", range, ",", ctx$group_criteria(to = ctx$row_n), ")")
  }
}

# n(): the row count of the table, or of the current row's group.
.n_translator <- function(args, ctx) {
  if (length(args)) stop("`n()` takes no arguments.", call. = FALSE)
  if (length(ctx$groups)) return(paste0("COUNTIFS(", ctx$group_criteria(), ")"))
  first <- rlang::sym(names(ctx$schema)[[1]])
  paste0("ROWS(", ctx$range(first), ")")
}

# row_number(): the current row's position in the table, or in its group.
.row_number <- function(args, ctx) {
  if (length(args)) {
    stop("`row_number()` translates with no arguments.", call. = FALSE)
  }
  if (length(ctx$groups)) {
    return(paste0("COUNTIFS(", ctx$group_criteria(to = ctx$row_n), ")"))
  }
  first <- rlang::sym(names(ctx$schema)[[1]])
  paste0("ROWS(", ctx$range(first, to = ctx$row_n), ")")
}

# min_rank(x): 1 for the smallest value, ties share the lowest rank.
.min_rank <- function(args, ctx) {
  col <- .one_column(args, "min_rank")
  range <- ctx$range(col, what = "min_rank()")
  cell <- ctx$cell(col)
  if (!length(ctx$groups)) return(paste0("RANK(", cell, ",", range, ",1)"))
  paste0("COUNTIFS(", ctx$group_criteria(), ",", range, ",\"<\"&", cell, ")+1")
}

# lag(x, n = 1, default = NA) / lead(): the value `n` rows up or down within
# the table or group. Past the edge it is `default`, NA() when not given.
.offset <- function(name, direction) {
  force(name); force(direction)
  function(args, ctx) {
    nms <- rlang::names2(args)
    pos <- args[!nms %in% c("n", "default")]
    if (length(pos) < 1L || length(pos) > 3L) {
      stop("`", name, "()` needs a value to shift.", call. = FALSE)
    }
    n <- if ("n" %in% nms) args[["n"]] else if (length(pos) >= 2L) pos[[2]] else 1L
    default <- if ("default" %in% nms) args[["default"]] else
      if (length(pos) >= 3L) pos[[3]] else NULL
    if (!is.numeric(n) || length(n) != 1L || n < 0 || n != as.integer(n)) {
      stop("`", name, "(n = )` must be a non-negative whole number.", call. = FALSE)
    }
    rows <- ctx$group_rows(what = paste0(name, "()"))
    target <- match(ctx$row_n, rows) + direction * as.integer(n)
    if (target < 1L || target > length(rows)) {
      return(if (is.null(default)) "NA()" else ctx$cell(default))
    }
    ctx$cell(pos[[1]], row = rows[[target]])
  }
}
