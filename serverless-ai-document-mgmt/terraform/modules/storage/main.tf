################################################################################
# Module: Storage
# S3 bucket (encrypted, versioned) + DynamoDB table + SNS + S3→Lambda trigger
################################################################################

# ── S3 Bucket ─────────────────────────────────────────────────
resource "aws_s3_bucket" "documents" {
  bucket        = "${var.name_prefix}-documents-${random_id.suffix.hex}"
  force_destroy = true
  tags          = var.tags
}

resource "aws_s3_bucket_versioning" "documents" {
  bucket = aws_s3_bucket.documents.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "documents" {
  bucket = aws_s3_bucket.documents.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_public_access_block" "documents" {
  bucket                  = aws_s3_bucket.documents.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_cors_configuration" "documents" {
  bucket = aws_s3_bucket.documents.id
  cors_rule {
    allowed_headers = ["Content-Type", "x-amz-date", "Authorization", "x-amz-security-token"]
    allowed_methods = ["GET", "PUT", "POST"]
    allowed_origins = ["*"]
    expose_headers  = ["ETag"]
    max_age_seconds = 3000
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "documents" {
  bucket = aws_s3_bucket.documents.id
  rule {
    id     = "expire-old-versions"
    status = "Enabled"
    noncurrent_version_expiration { noncurrent_days = 30 }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
}

# ── DynamoDB Table ────────────────────────────────────────────
resource "aws_dynamodb_table" "documents" {
  name         = "${var.name_prefix}-documents"
  billing_mode = "PAY_PER_REQUEST"   # No capacity planning, scales to 0
  hash_key     = "document_id"

  attribute {
    name = "document_id"
    type = "S"
  }

  attribute {
    name = "status"
    type = "S"
  }

  # GSI to query by status (e.g. GET /documents?status=ANALYZED)
  global_secondary_index {
    name            = "status-index"
    hash_key        = "status"
    projection_type = "ALL"
  }

  # Auto-delete items after TTL field (90 days default, set by Lambda)
  ttl {
    attribute_name = "ttl"
    enabled        = true
  }

  point_in_time_recovery { enabled = true }

  server_side_encryption { enabled = true }

  tags = var.tags
}

# ── SNS Topic for notifications ───────────────────────────────
resource "aws_sns_topic" "notifications" {
  name              = "${var.name_prefix}-notifications"
  kms_master_key_id = "alias/aws/sns"
  tags              = var.tags
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.notifications.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

# ── S3 → Lambda event notification ───────────────────────────
# Allows S3 to invoke the analyze Lambda when a file is uploaded
resource "aws_lambda_permission" "allow_s3_invoke" {
  statement_id  = "AllowS3Invoke"
  action        = "lambda:InvokeFunction"
  function_name = var.analyze_lambda_name
  principal     = "s3.amazonaws.com"
  source_arn    = aws_s3_bucket.documents.arn
}

resource "aws_s3_bucket_notification" "trigger_analysis" {
  bucket = aws_s3_bucket.documents.id

  lambda_function {
    lambda_function_arn = var.analyze_lambda_arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "uploads/"    # Only trigger for uploads, not for other prefixes
  }

  depends_on = [aws_lambda_permission.allow_s3_invoke]
}

resource "random_id" "suffix" { byte_length = 4 }
