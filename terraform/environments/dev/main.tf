terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

module "networking" {
  source = "../../modules/networking"

  project_name = "multi-tenant-marketplace"
  environment  = "dev"
  single_nat_gateway = true
}

module "cognito" {
  source = "../../modules/cognito"

  project_name = "multi-tenant-marketplace"
  environment  = "dev"
}

module "aurora" {
  source = "../../modules/aurora"

  project_name       = "multi-tenant-marketplace"
  environment        = "dev"
  vpc_id             = module.networking.vpc_id
  private_subnet_ids = module.networking.private_subnet_ids
  master_password    = var.db_password
}

variable "db_password" {
  type      = string
  sensitive = true
}

output "aurora_endpoint" {
  value = module.aurora.cluster_endpoint
}

output "aurora_database" {
  value = module.aurora.database_name
}

module "experiment_runner" {
  source = "../../modules/experiment-runner"

  project_name      = "multi-tenant-marketplace"
  environment       = "dev"
  vpc_id            = module.networking.vpc_id
  private_subnet_id = module.networking.private_subnet_ids[0]
}

output "runner_instance_id" {
  value = module.experiment_runner.instance_id
}