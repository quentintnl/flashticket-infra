variable "prefix" { type = string }
variable "functions_dir" { type = string }
variable "queue_url" { type = string }
variable "queue_arn" { type = string }
variable "orders_table" { type = string }
variable "orders_table_arn" { type = string }
variable "idempotency_table" { type = string }
variable "idempotency_table_arn" { type = string }
variable "stream_name" { type = string }
variable "stream_arn" { type = string }
variable "batch_size" { default = 10 }
variable "timeout" { default = 10 }
# ---------- Leviers d'économie (TD4, partie C)
# Mémoire : valeur tirée de la partie A (data/mesures-fonctions.csv) : 512 Mo est la taille
# la moins chère par invocation pour les deux fonctions (durée divisée par ~5 par rapport à 128 Mo).
variable "memory_size" {
  type    = number
  default = 512
}

# Rétention des journaux : 7 jours suffisent pour diagnostiquer un incident (le game day
# se mesure en minutes) ; au-delà, les journaux sont stockés et facturés sans être relus.
variable "log_retention_days" {
  type    = number
  default = 7
}
