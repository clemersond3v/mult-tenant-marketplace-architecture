variable "project_name" { type = string }
variable "environment"  { type = string }

variable "vpc_id" {
  type = string
}

variable "private_subnet_id" {
  description = "Subnet privada onde a instância será criada"
  type        = string
}

variable "instance_type" {
  description = "Tipo da instância que executa os scripts de medição"
  type        = string
  default     = "t3.micro"
}