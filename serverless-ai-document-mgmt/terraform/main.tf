################################################################################
# Serverless AI Document Management System — Root Module
# Author: [Your Name] | AWS SA Associate | AWS AI Practitioner | Terraform Associate
#
# ⚠️  Before first deploy:
#   1. Run bootstrap/ to create the S3 bucket + DynamoDB table
#   2. Replace bucket name below with output of bootstrap
#   3. Replace region with YOUR actual bucket region (check: aws s3api get-bucket-location --bucket NAME)
#   4. Update terraform.tfvars with your email
################################################################################

terraform {
  required_version = ">= 1.7.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # ── UPDATE THESE VALUES after running bootstrap/ ──────────────
  backend "s3" {
    bucket         = "your-terraform-state-bucket"   # ← replace with real bucket name
    key            = "serverless-ai-docs/terraform.tfstate"
    region         = "eu-west-2"                     # ← match your bucket's actual region
    encrypt        = true
    dynamodb_table = "terraform-state-lock"
  }
}

provider "aws" {
  region = var.aws_region
  default_tags {
    tags = {
      Project     = var.project_name
      Environment = var.environment
      ManagedBy   = "Terraform"
    }
  }
}

locals {
  name_prefix = "${var.project_name}-${var.environment}"
}

################################################################################
# Storage Module — S3 + DynamoDB + SNS
# Created FIRST — Lambda module needs the bucket ARN/name
################################################################################

module "storage" {
  source      = "./modules/storage"
  name_prefix = local.name_prefix
  alarm_email = var.alarm_email

  # S3 → Lambda trigger wired after Lambda module
  # (passed back in the s3_trigger resource inside storage module)
  analyze_lambda_arn  = module.lambda.analyze_handler_arn
  analyze_lambda_name = module.lambda.analyze_handler_name
}

################################################################################
# Lambda Module — 4 functions + shared Layer
# Needs: S3 bucket, DynamoDB table, SNS topic
################################################################################

module "lambda" {
  source      = "./modules/lambda"
  name_prefix = local.name_prefix

  s3_bucket_name = module.storage.bucket_name
  s3_bucket_arn  = module.storage.bucket_arn
  dynamodb_table = module.storage.dynamodb_table_name
  dynamodb_arn   = module.storage.dynamodb_arn
  sns_topic_arn  = module.storage.sns_topic_arn

  environment = var.environment
}

################################################################################
# API Gateway Module — REST API + API Key + Usage Plan
################################################################################

module "api_gateway" {
  source      = "./modules/api_gateway"
  name_prefix = local.name_prefix
  environment = var.environment

  upload_lambda_arn      = module.lambda.upload_handler_arn
  upload_lambda_name     = module.lambda.upload_handler_name
  list_lambda_arn        = module.lambda.list_handler_arn
  list_lambda_name       = module.lambda.list_handler_name
  delete_lambda_arn      = module.lambda.delete_handler_arn
  delete_lambda_name     = module.lambda.delete_handler_name
}

################################################################################
# Monitoring — CloudWatch Alarms + Dashboard
################################################################################

module "monitoring" {
  source      = "./modules/monitoring"
  name_prefix = local.name_prefix
  alarm_email = var.alarm_email

  upload_function_name  = module.lambda.upload_handler_name
  analyze_function_name = module.lambda.analyze_handler_name
  list_function_name    = module.lambda.list_handler_name
  delete_function_name  = module.lambda.delete_handler_name
  api_id                = module.api_gateway.api_id
  dynamodb_table        = module.storage.dynamodb_table_name
}
