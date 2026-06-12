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