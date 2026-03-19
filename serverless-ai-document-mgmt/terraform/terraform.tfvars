################################################################################
# terraform.tfvars — Dev Environment
#
# ⚠️  BEFORE RUNNING terraform init:
#   1. Run bootstrap/ first to create S3 bucket + DynamoDB lock table
#   2. Copy the bucket name from bootstrap output → update main.tf backend block
#   3. Verify region matches your bucket: aws s3api get-bucket-location --bucket NAME
#   4. Replace alarm_email with your real email address
################################################################################

environment  = "dev"
project_name = "ai-docs"
aws_region   = "eu-west-2"     # ← match this to your S3 bucket's region
alarm_email  = "your.email@example.com"   # ← replace with your real email
