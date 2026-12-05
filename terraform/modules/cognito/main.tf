resource "aws_cognito_user_pool" "main" {
  name = "${var.project_name}-${var.environment}-user-pool"

  # Self-service: usuário se cadastra e confirma pelo e-mail
  admin_create_user_config {
    allow_admin_create_user_only = false
  }
  
  auto_verified_attributes = ["email"]
  username_attributes      = ["email"]

  # Política de senhas
  password_policy {
    minimum_length    = var.password_minimum_length
    require_uppercase = var.password_require_uppercase
    require_lowercase = var.password_require_lowercase
    require_numbers   = var.password_require_numbers
    require_symbols   = var.password_require_symbols
  }

  # Atributos customizados do modelo de identidade
  schema {
    name                = "roles"
    attribute_data_type = "String"
    mutable             = true

    string_attribute_constraints {
      min_length = 1
      max_length = 256
    }
  }

  # Configuração de e-mail para confirmação de cadastro
  email_configuration {
    email_sending_account = "COGNITO_DEFAULT"
  }

  tags = {
    Name        = "${var.project_name}-${var.environment}-user-pool"
    Environment = var.environment
    Project     = var.project_name
  }
}

# App Client — usado pelos serviços internos para autenticar usuários
resource "aws_cognito_user_pool_client" "main" {
  name         = "${var.project_name}-${var.environment}-app-client"
  user_pool_id = aws_cognito_user_pool.main.id

  # Sem client secret — adequado para aplicações mobile e SPA
  generate_secret = false

  # Fluxos de autenticação permitidos
  explicit_auth_flows = [
    "ALLOW_USER_PASSWORD_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH",
    "ALLOW_USER_SRP_AUTH"
  ]

  # Validade dos tokens
  access_token_validity  = 1    # 1 hora
  id_token_validity      = 1    # 1 hora
  refresh_token_validity = 30   # 30 dias

  token_validity_units {
    access_token  = "hours"
    id_token      = "hours"
    refresh_token = "days"
  }
}