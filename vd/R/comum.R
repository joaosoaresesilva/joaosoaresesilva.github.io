suppressPackageStartupMessages({
  library(tidyverse)
  library(httr2)
  library(lubridate)
  library(scales)
  library(slider)
})

dir.create("imagens", showWarnings = FALSE)
dir.create("dados", showWarnings = FALSE)

.cache_ec <- new.env()

# # Um único ponto de acesso à API: cada pedido é feito só uma vez por execução
# pedir_ec <- function(.caminho, ...) {
#   q <- list(...)
#   chave <- paste(c(.caminho, names(q), unlist(q)), collapse = "|")
#   if (!is.null(.cache_ec[[chave]])) return(.cache_ec[[chave]])
# 
#   req <- request("https://api.energy-charts.info/v2") |>
#     req_url_path_append(.caminho)
#   # do.call() passa cada parâmetro à função com o respetivo nome
#   req <- do.call(req_url_query, c(list(req), q))
# 
#   resp <- req |>
#     req_timeout(45) |>
#     req_throttle(rate = 30 / 60) |>   # ajustar se a API permitir mais
#     req_retry(
#       max_tries = 3,
#       is_transient = \(r) resp_status(r) %in% c(408, 429) || resp_status(r) >= 500
#     ) |>
#     req_perform() |>
#     resp_body_json(simplifyVector = TRUE)
# 
#   d <- resp$data
#   stopifnot(is.data.frame(d), nrow(d) > 0, !is.null(d$timestamp))
# 
#   ts <- if (is.numeric(d$timestamp)) {
#     as_datetime(d$timestamp, tz = "Europe/Lisbon")
#   } else {
#     ymd_hms(d$timestamp, tz = "Europe/Lisbon", truncated = 1)
#   }
#   stopifnot(!anyNA(ts))   # falha em vez de inventar carimbos temporais
# 
#   out <- bind_cols(
#     tibble(ts = ts, dt_h = as.numeric(resp$interval_minutes %||% 15) / 60),
#     as_tibble(d$values) |> mutate(across(everything(), as.numeric))
#   )
#   assign(chave, out, envir = .cache_ec)
#   out
# }




descarregar_ec <- function(.caminho, q) {
  req <- request("https://api.energy-charts.info/v2") |>
    req_url_path_append(.caminho)
  req <- do.call(req_url_query, c(list(req), q))
  
  resp <- req |>
    req_timeout(90) |>
    req_throttle(rate = 30 / 60) |>   # baixar se aparecer erro 429
    req_retry(
      max_tries = 3,
      retry_on_failure = TRUE,        # repete após timeout
      is_transient = \(r) resp_status(r) %in% c(408, 429) || resp_status(r) >= 500
    ) |>
    req_perform() |>
    resp_body_json(simplifyVector = TRUE)
  
  d <- resp$data
  stopifnot(is.data.frame(d), nrow(d) > 0, !is.null(d$timestamp))
  
  ts <- if (is.numeric(d$timestamp)) {
    as_datetime(d$timestamp, tz = "Europe/Lisbon")
  } else {
    ymd_hms(d$timestamp, tz = "Europe/Lisbon", truncated = 1)
  }
  stopifnot(!anyNA(ts))
  
  bind_cols(
    tibble(ts = ts, dt_h = as.numeric(resp$interval_minutes %||% 15) / 60),
    as_tibble(d$values) |> mutate(across(everything(), as.numeric))
  )
}

# Cache em memória e em disco: se a API falhar, usa a última cópia guardada
pedir_ec <- function(.caminho, ...) {
  q <- list(...)
  chave <- paste(c(.caminho, names(q), unlist(q)), collapse = "|")
  if (!is.null(.cache_ec[[chave]])) return(.cache_ec[[chave]])
  
  ficheiro <- file.path("dados", paste0(gsub("[^A-Za-z0-9-]", "_", chave), ".rds"))
  
  out <- tryCatch({
    novo <- descarregar_ec(.caminho, q)
    saveRDS(novo, ficheiro)
    novo
  }, error = \(e) {
    if (!file.exists(ficheiro)) stop(e)
    message("API falhou, a usar cópia de ", file.mtime(ficheiro))
    readRDS(ficheiro)
  })
  
  assign(chave, out, envir = .cache_ec)
  out
}




obter_preco <- function(bzn, ini, fim) {
  pedir_ec("price", bzn = bzn, start = as.character(ini), end = as.character(fim)) |>
    select(ts, preco = day_ahead_price) |>
    filter(is.finite(preco))
}

obter_potencia <- function(pais, ini, fim) {
  pedir_ec("public_power", country = pais, start = as.character(ini), end = as.character(fim))
}

# Soma as séries cujo nome corresponde ao padrão
somar <- function(df, padrao) {
  cols <- grep(padrao, names(df), ignore.case = TRUE, value = TRUE)
  if (!length(cols)) stop("Nenhuma série corresponde a: ", padrao)
  rowSums(df[cols], na.rm = TRUE)
}

# Apenas a carga: "load" sozinho, sem residual_load nem quotas renováveis
PADRAO_CARGA <- "^load$"

media_horaria <- function(df) {
  df |>
    group_by(hora_ts = floor_date(ts, "hour")) |>
    summarise(across(where(is.numeric), \(x) mean(x, na.rm = TRUE)), .groups = "drop")
}

tema_rel <- function() {
  theme_minimal(base_size = 11) +
    theme(plot.title = element_text(face = "bold", size = 13),
          plot.subtitle = element_text(size = 8.5, color = "grey30"),
          legend.position = "bottom")
}

mostrar_e_gravar <- function(p, nome, w = 10.5, h = 6.5) {
  print(p)
  ggsave(file.path("imagens", nome), p, width = w, height = h, dpi = 300, bg = "white")
}
