output "user_pool_id" {
  description = "ID do User Pool do Cognito"
  value       = aws_cognito_user_pool.main.id
}

output "user_pool_arn" {
  description = "ARN do User Pool do Cognito"
  value       = aws_cognito_user_pool.main.arn
}

output "app_client_id" {
  description = "ID do App Client"
  value       = aws_cognito_user_pool_client.main.id
}

output "user_pool_endpoint" {
  description = "Endpoint do User Pool para autenticação"
  value       = aws_cognito_user_pool.main.endpoint
}