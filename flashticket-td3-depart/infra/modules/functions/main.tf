locals {
  assume_lambda = jsonencode({
    Version = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole",
    Principal = { Service = "lambda.amazonaws.com" } }]
  })
}

# ---------- IAM (jour 1, ARN branchés sur les vraies ressources)
resource "aws_iam_role" "create_order" {
  name               = "${var.prefix}-create-order"
  assume_role_policy = local.assume_lambda
}

resource "aws_iam_role_policy" "create_order" {
  role = aws_iam_role.create_order.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{ Sid = "PublishToOrdersQueue", Effect = "Allow",
    Action = "sqs:SendMessage", Resource = var.queue_arn }]
  })
}

resource "aws_iam_role" "process_order" {
  name               = "${var.prefix}-process-order"
  assume_role_policy = local.assume_lambda
}

resource "aws_iam_role_policy" "process_order" {
  role = aws_iam_role.process_order.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid    = "ConsumeOrdersQueue", Effect = "Allow",
        Action = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"],
      Resource = var.queue_arn },
      { Sid    = "WriteTables", Effect = "Allow",
        Action = ["dynamodb:PutItem", "dynamodb:GetItem", "dynamodb:UpdateItem"],
      Resource = [var.orders_table_arn, var.idempotency_table_arn] },
      { Sid = "PublishSales", Effect = "Allow",
      Action = "kinesis:PutRecord", Resource = var.stream_arn }
    ]
  })
}

# ---------- Journaux (levier 2 : rétention illimitée -> 7 jours)
# Déclarés avant les fonctions (voir depends_on) : sinon Lambda crée le groupe lui-même
# à la première invocation, sans rétention, et Terraform ne peut plus le créer.
resource "aws_cloudwatch_log_group" "create_order" {
  name              = "/aws/lambda/create-order"
  retention_in_days = var.log_retention_days
}

resource "aws_cloudwatch_log_group" "process_order" {
  name              = "/aws/lambda/process-order"
  retention_in_days = var.log_retention_days
}

# ---------- create-order (Node, zip construit par npm run package)
resource "aws_lambda_function" "create_order" {
  function_name    = "create-order"
  runtime          = "nodejs20.x"
  handler          = "index.handler"
  role             = aws_iam_role.create_order.arn
  filename         = "${var.functions_dir}/create-order/create-order.zip"
  source_code_hash = filebase64sha256("${var.functions_dir}/create-order/create-order.zip")
  timeout          = var.timeout
  memory_size      = var.memory_size # levier 1 : 128 Mo (défaut) -> 512 Mo
  environment { variables = { QUEUE_URL = var.queue_url } }
  depends_on = [aws_cloudwatch_log_group.create_order]
}

resource "aws_lambda_function_url" "create_order" {
  function_name      = aws_lambda_function.create_order.function_name
  authorization_type = "NONE"
}

# ---------- process-order (Python, zippé par Terraform)
data "archive_file" "process_order" {
  type        = "zip"
  source_file = "${var.functions_dir}/process-order/handler.py"
  output_path = "${path.module}/.build/process-order.zip"
}

resource "aws_lambda_function" "process_order" {
  function_name    = "process-order"
  runtime          = "python3.12"
  handler          = "handler.handler"
  role             = aws_iam_role.process_order.arn
  filename         = data.archive_file.process_order.output_path
  source_code_hash = data.archive_file.process_order.output_base64sha256
  timeout          = var.timeout
  memory_size      = var.memory_size # levier 1 : 128 Mo (défaut) -> 512 Mo
  depends_on       = [aws_cloudwatch_log_group.process_order]
  environment {
    variables = {
      TABLE_ORDERS      = var.orders_table
      TABLE_IDEMPOTENCY = var.idempotency_table
      STREAM_NAME       = var.stream_name
    }
  }
}

# ---------- lien file -> fonction
resource "aws_lambda_event_source_mapping" "orders" {
  event_source_arn        = var.queue_arn
  function_name           = aws_lambda_function.process_order.arn
  batch_size              = var.batch_size
  function_response_types = ["ReportBatchItemFailures"]
}