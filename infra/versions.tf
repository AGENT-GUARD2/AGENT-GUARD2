###############################
# Terraform and State Backend
###############################

terraform {
  required_version = "~> 1.13.5"
  backend "s3" {
    encrypt      = true
    use_lockfile = true
  }
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74.0"
    }
  }
}

###############################
# AWS Provider
###############################

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = "AGENT-GUARD", Environment = var.environment, ManagedBy = "Terraform" }
  }
}

###############################
# Environment Configuration
###############################

variable "environment" {
  type = string
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "Environment must be dev or prod."
  }
}

variable "region" {
  type    = string
  default = "eu-west-3"
}

###############################
# Resource Naming and AWS Context
###############################

locals {
  name = "agent-guard-${var.environment}"
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
