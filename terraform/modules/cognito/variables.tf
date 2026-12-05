variable "project_name" {
  description = "Nome do projeto, usado como prefixo nos recursos"
  type        = string
}

variable "environment" {
  description = "Ambiente de deploy (dev, staging, prod)"
  type        = string
}

variable "password_minimum_length" {
  description = "Tamanho mínimo da senha"
  type        = number
  default     = 8
}

variable "password_require_uppercase" {
  description = "Exige letra maiúscula na senha"
  type        = bool
  default     = true
}

variable "password_require_lowercase" {
  description = "Exige letra minúscula na senha"
  type        = bool
  default     = true
}

variable "password_require_numbers" {
  description = "Exige número na senha"
  type        = bool
  default     = true
}

variable "password_require_symbols" {
  description = "Exige símbolo na senha"
  type        = bool
  default     = false
}