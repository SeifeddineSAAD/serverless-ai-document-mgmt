################################################################################
# Outputs — Serverless AI Document Management System
################################################################################

output "api_url" {
  description = "Base URL of the REST API"
  value       = module.api_gateway.api_url
}

output "api_key_id" {
  description = "API Key ID — retrieve value with: aws apigateway get-api-key --api-key <id> --include-value"
  value       = module.api_gateway.api_key_id
}

output "s3_bucket_name" {
  description = "S3 bucket where documents are stored"
  value       = module.storage.bucket_name
}

output "dynamodb_table_name" {
  description = "DynamoDB table name"
  value       = module.storage.dynamodb_table_name
}

output "quick_test_commands" {
  description = "Ready-to-use curl commands to test the API"
  value = <<-EOT
    # 1. Get your API key value:
    aws apigateway get-api-key --api-key ${module.api_gateway.api_key_id} --include-value --query value --output text

    # 2. Upload a document (replace KEY with the value above):
    curl -X POST ${module.api_gateway.api_url}/documents \
      -H "Content-Type: application/json" \
      -H "x-api-key: KEY" \
      -d '{"filename":"test.jpg","content_type":"image/jpeg"}'

    # 3. List all documents:
    curl ${module.api_gateway.api_url}/documents \
      -H "x-api-key: KEY"
  EOT
}
