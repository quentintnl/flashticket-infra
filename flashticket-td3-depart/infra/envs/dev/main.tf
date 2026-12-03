variable "prefix" { default = "flashticket" }

module "network" {
  source = "../../modules/network"
}

module "messaging" {
  source = "../../modules/messaging"
  prefix = var.prefix
}

module "functions" {
  source                = "../../modules/functions"
  prefix                = var.prefix
  functions_dir         = "${path.root}/../../../../flashticket-td2-depart/functions"
  queue_url             = module.messaging.queue_url
  queue_arn             = module.messaging.queue_arn
  orders_table          = module.messaging.orders_table
  orders_table_arn      = module.messaging.orders_table_arn
  idempotency_table     = module.messaging.idempotency_table
  idempotency_table_arn = module.messaging.idempotency_table_arn
  stream_name           = module.messaging.stream_name
  stream_arn            = module.messaging.stream_arn
}

output "queue_url" { value = module.messaging.queue_url }
output "dlq_url" { value = module.messaging.dlq_url }
output "stream_name" { value = module.messaging.stream_name }
output "create_order_url" { value = module.functions.create_order_url }
output "vpc_id" { value = module.network.vpc_id }