# Package-private environment holding the active translator dispatch table.
# Each entry is function(args, ctx) -> character(1), where:
#   args : list of already-translated child strings, in source order
#   ctx  : list with at least `schema` (named char vec: column-name -> letter)
#          and `row_n` (1-based sheet row of the current data cell)
the <- new.env(parent = emptyenv())
the$translators <- list()

#' Return the active Sheets-formula translator dispatch table
#'
#' Each entry is keyed by the R call head it translates (e.g. `"+"`,
#' `"ifelse"`) and is a function `function(args, ctx) -> character(1)`.
#'
#' @return A named list of translator functions.
#' @export
sheet_translators <- function() {
  as.list(the$translators)
}

#' Register or remove a Sheets-formula translator
#'
#' A translator turns one R call into a formula fragment. By default it works
#' row by row: it receives its arguments already translated to the current
#' row's cells (`sales - cost` reaches `-` as `list("B2", "C2")`). A translator
#' registered with `quoted = TRUE` instead receives its arguments as the
#' unevaluated R expressions, so it can decide what a column name means: the
#' current cell, the whole column, or a running range. That is how the
#' built-in whole-column functions (`sum()`, `cumsum()`, `lag()`, ...) work.
#'
#' `ctx` carries `schema` (column name to letter), `row_n` (the current
#' sheet row), `first_row` and `last_row` (the data rows), and `groups` (the
#' [group_by()][dplyr::group_by] columns in effect). For quoted translators
#' it also carries helpers:
#'
#' * `ctx$cell(expr, row = ctx$row_n)`: translate an expression at a row.
#' * `ctx$range(col, to = NULL)`: the column's data range, `$B$2:$B$9`; with
#'   `to`, the running range `$B$2:$B5`.
#' * `ctx$group_criteria(to = NULL)`: the criteria arguments of a
#'   `SUMIFS`-family call that keep the current row's group.
#' * `ctx$group_rows()`: the sheet rows in the current row's group.
#'
#' @param name Single non-empty character string. The R call head to
#'   translate (e.g. `"pmax"`, `"paste0"`).
#' @param fn A function `function(args, ctx) -> character(1)` that returns a
#'   formula fragment, or `NULL` to remove the translator.
#' @param quoted Single logical. If `TRUE`, `fn` receives its arguments as
#'   unevaluated expressions instead of translated cells. Defaults to `FALSE`.
#'
#' @return Invisibly, the previous translator at `name` (or `NULL`).
#'
#' @examples
#' # A whole-column spread: the column's MAX minus its MIN.
#' register_sheet_translator("spread", function(args, ctx) {
#'   r <- ctx$range(args[[1]])
#'   paste0("MAX(", r, ")-MIN(", r, ")")
#' }, quoted = TRUE)
#' magic.table(data.frame(sales = c(3, 1, 2))) |>
#'   dplyr::mutate(width = spread(sales)) |>
#'   as_sheet_cells()
#' register_sheet_translator("spread", NULL)
#' @export
register_sheet_translator <- function(name, fn, quoted = FALSE) {
  if (!is.character(name) || length(name) != 1L || is.na(name) || !nzchar(name)) {
    stop("`name` must be a single non-empty character string.", call. = FALSE)
  }
  if (!is.null(fn) && !is.function(fn)) {
    stop("`fn` must be a function or NULL.", call. = FALSE)
  }
  if (!is.logical(quoted) || length(quoted) != 1L || is.na(quoted)) {
    stop("`quoted` must be a single TRUE or FALSE.", call. = FALSE)
  }
  if (!is.null(fn)) {
    attr(fn, "quoted") <- if (quoted) TRUE else NULL
  }
  prev <- the$translators[[name]]
  if (is.null(fn)) {
    the$translators[[name]] <- NULL
  } else {
    the$translators[[name]] <- fn
  }
  invisible(prev)
}

# ---- v1 defaults ----------------------------------------------------------

# Helper: build a translator for a left-associative binary infix operator.
# We parenthesize each arg so precedence is preserved when nested expressions
# bubble up. The parens are slightly noisy but correct.
.binop <- function(symbol) {
  force(symbol)
  function(args, ctx) {
    if (length(args) != 2L) {
      stop("operator `", symbol, "` expects 2 arguments, got ", length(args),
           ".", call. = FALSE)
    }
    paste0("(", args[[1]], ")", symbol, "(", args[[2]], ")")
  }
}

# Helper: a binary infix where the two sides should be parenthesized for
# safety. Conceptually distinct from `.binop` (comparison semantics) so we can
# tighten parens differently later; identical code today.
.infix <- .binop

# Helper: build a translator that emits FN(arg1,arg2,...) for any arity.
.fn_call <- function(sheet_name) {
  force(sheet_name)
  function(args, ctx) {
    paste0(sheet_name, "(", paste(args, collapse = ","), ")")
  }
}

.install_defaults <- function() {
  # Arithmetic
  the$translators[["+"]] <- .binop("+")
  the$translators[["-"]] <- function(args, ctx) {
    # `-` is unary or binary; handle both.
    if (length(args) == 1L) return(paste0("-(", args[[1]], ")"))
    if (length(args) == 2L) return(paste0("(", args[[1]], ")-(", args[[2]], ")"))
    stop("operator `-` expects 1 or 2 arguments, got ", length(args), ".",
         call. = FALSE)
  }
  the$translators[["*"]] <- .binop("*")
  the$translators[["/"]] <- .binop("/")
  the$translators[["^"]] <- .binop("^")

  # Grouping: `(x)` parses as a call to `(`. Pass the inner fragment through;
  # the surrounding operator's translator adds parens where precedence needs them.
  the$translators[["("]] <- function(args, ctx) {
    if (length(args) != 1L) {
      stop("grouping `(` expects 1 argument, got ", length(args), ".",
           call. = FALSE)
    }
    args[[1]]
  }

  # Comparisons (`==` -> `=`, `!=` -> `<>`)
  the$translators[["<"]]  <- .infix("<")
  the$translators[["<="]] <- .infix("<=")
  the$translators[[">"]]  <- .infix(">")
  the$translators[[">="]] <- .infix(">=")
  the$translators[["=="]] <- .infix("=")
  the$translators[["!="]] <- .infix("<>")

  # Logical (function-form in Sheets)
  the$translators[["&"]] <- .fn_call("AND")
  the$translators[["|"]] <- .fn_call("OR")
  the$translators[["!"]] <- function(args, ctx) {
    if (length(args) != 1L) {
      stop("operator `!` expects 1 argument, got ", length(args), ".",
           call. = FALSE)
    }
    paste0("NOT(", args[[1]], ")")
  }

  # Conditional
  the$translators[["ifelse"]] <- .fn_call("IF")

  # Curated math/stat
  the$translators[["abs"]]   <- .fn_call("ABS")
  the$translators[["round"]] <- .fn_call("ROUND")
  the$translators[["sqrt"]]  <- .fn_call("SQRT")
  the$translators[["pmin"]]  <- .fn_call("MIN")
  the$translators[["pmax"]]  <- .fn_call("MAX")

  # Predicates
  # A missing value in the sheet is a blank cell or #N/A (from NA(), lag(),
  # an unmatched lookup); ISBLANK alone misses the second.
  the$translators[["is.na"]] <- function(args, ctx) {
    .arity(args, 1L, "is.na")
    .is_missing(args[[1]])
  }

  # More math
  the$translators[["log"]] <- function(args, ctx) {
    if (length(args) == 1L) return(paste0("LN(", args[[1]], ")"))
    if (length(args) == 2L) return(paste0("LOG(", args[[1]], ",", args[[2]], ")"))
    stop("`log` expects 1 or 2 arguments, got ", length(args), ".", call. = FALSE)
  }
  the$translators[["log10"]]   <- .fn_call("LOG10")
  the$translators[["log2"]]    <- function(args, ctx) {
    .arity(args, 1L, "log2")
    paste0("LOG(", args[[1]], ",2)")
  }
  the$translators[["exp"]]     <- .fn_call("EXP")
  # INT rounds down toward minus infinity, which is R's floor().
  the$translators[["floor"]]   <- .fn_call("INT")
  the$translators[["ceiling"]] <- .fn_call("CEILING.MATH")
  the$translators[["trunc"]]   <- .fn_call("TRUNC")
  the$translators[["sign"]]    <- .fn_call("SIGN")
  # MOD takes the sign of the divisor, like R's %%.
  the$translators[["%%"]]      <- .fn_call("MOD")
  the$translators[["%/%"]]     <- function(args, ctx) {
    .arity(args, 2L, "%/%")
    paste0("INT((", args[[1]], ")/(", args[[2]], "))")
  }

  # Text
  the$translators[["nchar"]]   <- .fn_call("LEN")
  the$translators[["toupper"]] <- .fn_call("UPPER")
  the$translators[["tolower"]] <- .fn_call("LOWER")
  the$translators[["substr"]]  <- function(args, ctx) {
    .arity(args, 3L, "substr")
    # R starts at 1 when start < 1 and returns "" when stop < start; MID
    # errors on both, so clamp.
    start <- paste0("MAX(", args[[2]], ",1)")
    paste0("MID(", args[[1]], ",", start, ",MAX(0,(", args[[3]], ")-", start,
           "+1))")
  }
  the$translators[["paste0"]]  <- function(args, ctx) {
    .no_collapse(args, "paste0")
    paste0("CONCATENATE(", paste(args, collapse = ","), ")")
  }
  the$translators[["paste"]] <- structure(function(args, ctx) {
    .no_collapse(args, "paste")
    nms <- rlang::names2(args)
    sep <- if ("sep" %in% nms) ctx$cell(args[["sep"]]) else '" "'
    parts <- vapply(args[nms != "sep"], ctx$cell, character(1))
    paste0("CONCATENATE(", paste(parts, collapse = paste0(",", sep, ",")), ")")
  }, quoted = TRUE)

  # More conditionals
  the$translators[["if_else"]] <- function(args, ctx) {
    if (length(args) != 3L) {
      stop("`if_else` translates with 3 arguments (condition, true, false); ",
           "got ", length(args), ".", call. = FALSE)
    }
    paste0("IF(", paste(args, collapse = ","), ")")
  }
  the$translators[["case_when"]] <- structure(.case_when, quoted = TRUE)
  the$translators[["coalesce"]] <- function(args, ctx) {
    if (length(args) < 1L) {
      stop("`coalesce` needs at least 1 argument.", call. = FALSE)
    }
    out <- args[[length(args)]]
    for (a in rev(args[-length(args)])) {
      out <- paste0("IF(", .is_missing(a), ",", out, ",", a, ")")
    }
    out
  }
  the$translators[["between"]] <- function(args, ctx) {
    .arity(args, 3L, "between")
    paste0("AND((", args[[1]], ")>=(", args[[2]], "),(", args[[1]], ")<=(",
           args[[3]], "))")
  }
  the$translators[["%in%"]] <- structure(.in_translator, quoted = TRUE)

  .install_column_translators()
}

# The formula test for a missing value: a blank cell or #N/A.
.is_missing <- function(a) {
  paste0("OR(ISBLANK(", a, "),ISNA(", a, "))")
}

# Stop unless a translator got exactly `n` arguments.
.arity <- function(args, n, name) {
  if (length(args) != n) {
    stop("`", name, "` expects ", n, " argument", if (n != 1L) "s",
         ", got ", length(args), ".", call. = FALSE)
  }
}

# paste()/paste0() with `collapse` folds a column into one string, which has
# no per-row formula.
.no_collapse <- function(args, name) {
  if ("collapse" %in% rlang::names2(args)) {
    stop("`", name, "(collapse = )` is not supported; it folds a column into ",
         "one value.", call. = FALSE)
  }
}

# case_when(cond ~ value, ..., .default = value) -> nested IF(). A final
# `TRUE ~ value` is the default; with no default an unmatched row is NA().
.case_when <- function(args, ctx) {
  nms <- rlang::names2(args)
  default <- if (".default" %in% nms) ctx$cell(args[[".default"]]) else "NA()"
  cases <- args[nms != ".default"]
  for (f in cases) {
    if (!rlang::is_formula(f, lhs = TRUE)) {
      stop("`case_when` arguments must be two-sided formulas `condition ~ value`.",
           call. = FALSE)
    }
  }
  out <- default
  for (f in rev(cases)) {
    lhs <- rlang::f_lhs(f)
    rhs <- ctx$cell(rlang::f_rhs(f))
    out <- if (isTRUE(lhs)) rhs else paste0("IF(", ctx$cell(lhs), ",", rhs, ",", out, ")")
  }
  out
}

# x %in% c("a", "b") -> OR(x="a",x="b"); x %in% other_column -> a COUNTIF over
# that column's data range.
.in_translator <- function(args, ctx) {
  .arity(args, 2L, "%in%")
  lhs <- ctx$cell(args[[1]])
  rhs <- args[[2]]
  if (rlang::is_symbol(rhs)) {
    return(paste0("(COUNTIF(", ctx$range(rhs, what = "%in%"), ",", lhs, ")>0)"))
  }
  values <- if (rlang::is_call(rhs, "c")) as.list(rhs)[-1L] else as.list(rhs)
  tests <- vapply(values, function(v) paste0("(", lhs, ")=(", ctx$cell(v), ")"),
                  character(1))
  if (length(tests) == 1L) return(tests)
  paste0("OR(", paste(tests, collapse = ","), ")")
}

# Install defaults at package load.
.onLoad <- function(libname, pkgname) {
  .install_defaults()
}

# Also install at source time so devtools::load_all() / tests work without
# depending on .onLoad firing.
.install_defaults()
