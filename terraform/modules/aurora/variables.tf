variable "project_name" { type = string }
variable "environment"  { type = string }

variable "vpc_id" {
  description = "ID da VPC onde o cluster será criado"
  type        = string
}

variable "private_subnet_ids" {
  description = "Subnets privadas para o DB subnet group (mínimo duas AZs)"
  type        = list(string)
}

variable "vpc_cidr" {
  description = "CIDR da VPC, usado na regra de entrada do security group"
  type        = string
  default     = "10.0.0.0/16"
}

variable "engine_version" {
  description = "Versão do Aurora PostgreSQL"
  type        = string
  default     = "17.11"
}

variable "instance_class" {
  description = "Classe da instância; fixa por exigência metodológica"
  type        = string
  default     = "db.t4g.medium"
}

variable "database_name" {
  type    = string
  default = "marketplace"
}

variable "master_username" {
  type    = string
  default = "tccadmin"
}

variable "master_password" {
  description = "Senha do usuário master; fornecida via variável de ambiente"
  type        = string
  sensitive   = true
}

variable "performance_insights_enabled" {
  description = "Coleta de métricas internas do banco para o experimento"
  type        = bool
  default     = true
}