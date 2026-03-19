################################################################################
# Bootstrap — Remote State for Serverless AI Document System
#
# Run this ONCE before anything else:
#   cd bootstrap/
#   terraform init
#   terraform apply
#
# Then copy the output bucket name into ../main.tf backend block.
# Check your bucket region: aws s3api get-bucket-location --bucket NAME
################################################################################

terraform {
  required_version = ">= 1.7.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
  # No remote backend here — bootstrap state stays local on purpose
}

variable "aws_region" {
  type    = string
  default = "eu-west-2"
  description = "Region where the state bucket will be created. Must match backend region in main.tf."
}

variable "project_name" {
  type    = string
  default = "ai-docs"
}

provider "aws" {
  region = var.aws_region
}

resource "random_id" "suffix" {
  byte_length = 4
}

# ── S3 State Bucket ───────────────────────────────────────────
resource "aws_s3_bucket" "state" {
  bucket        = "${var.project_name}-tf-state-${random_id.suffix.hex}"
  force_destroy = false

  tags = {
    Name      = "Terraform State — ${var.project_name}"
    ManagedBy = "Terraform Bootstrap"
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ── DynamoDB Lock Table ───────────────────────────────────────
resource "aws_dynamodb_table" "lock" {
  name         = "terraform-state-lock"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"

  attribute {
    name = "LockID"
    type = "S"
  }

  tags = {
    Name      = "Terraform State Lock"
    ManagedBy = "Terraform Bootstrap"
  }
}

# ── Outputs ───────────────────────────────────────────────────
output "bucket_name" {
  value       = aws_s3_bucket.state.bucket
  description = "Copy this value into main.tf → backend \"s3\" { bucket = \"...\" }"
}

output "bucket_region" {
  value       = var.aws_region
  description = "Copy this value into main.tf → backend \"s3\" { region = \"...\" }"
}

output "dynamodb_table" {
  value       = aws_dynamodb_table.lock.name
  description = "Copy into main.tf → backend \"s3\" { dynamodb_table = \"...\" }"
}

output "next_steps" {
  value = <<-EOT
    ✅ Bootstrap complete! Now:
    1. Open terraform/main.tf
    2. Update backend "s3" block:
         bucket         = "${aws_s3_bucket.state.bucket}"
         region         = "${var.aws_region}"
         dynamodb_table = "${aws_dynamodb_table.lock.name}"
    3. Update terraform/terraform.tfvars:
         aws_region = "${var.aws_region}"
    4. Run: cd ../terraform && terraform init
  EOT
}
