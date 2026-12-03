variable "prefix" {
  default = "flashticket"
}

variable "visibility_timeout" {
  default = 60
}

variable "max_receive_count" {
  default = 3
}

variable "orders_table_name" {
  default = "orders"
}

variable "idempotency_table_name" {
  default = "idempotency"
}

variable "stream_shard_count" {
  default = 1
}