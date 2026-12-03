output "create_order_url" { value = aws_lambda_function_url.create_order.function_url }
output "role_arns" {
  value = {
    create_order  = aws_iam_role.create_order.arn
    process_order = aws_iam_role.process_order.arn
  }
}