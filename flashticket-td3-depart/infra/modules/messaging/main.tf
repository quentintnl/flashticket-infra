# ---------- SQS : la DLQ  (= aws sqs create-queue --queue-name flashticket-orders-dlq)
resource "aws_sqs_queue" "dlq" {
  name = "${var.prefix}-orders-dlq"
}

# ---------- SQS : la file principale (visibilité 60 s, 3 réceptions puis DLQ)
# Plus besoin de récupérer l'ARN de la DLQ avec get-queue-attributes :
# Terraform le connaît directement (aws_sqs_queue.dlq.arn).
# Et jsonencode remplace tous les \\\" du script.
resource "aws_sqs_queue" "orders" {
  name                       = "${var.prefix}-orders"
  visibility_timeout_seconds = var.visibility_timeout

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = var.max_receive_count
  })
}

# ---------- DynamoDB : table orders (clé orderId)
resource "aws_dynamodb_table" "orders" {
  name         = var.orders_table_name
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "orderId"

  attribute {
    name = "orderId"
    type = "S"
  }
}

# ---------- DynamoDB : table idempotency (clé pk, TTL sur ttl)
# Le "update-time-to-live" du script devient le bloc ttl ci-dessous.
resource "aws_dynamodb_table" "idempotency" {
  name         = var.idempotency_table_name
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "pk"

  attribute {
    name = "pk"
    type = "S"
  }

  ttl {
    attribute_name = "ttl"
    enabled        = true
  }
}

# ---------- Kinesis : stream flashticket-sales (1 shard)
resource "aws_kinesis_stream" "sales" {
  name        = "${var.prefix}-sales"
  shard_count = var.stream_shard_count
}