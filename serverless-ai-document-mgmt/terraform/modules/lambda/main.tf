################################################################################
# Module: Lambda
# 4 Lambda functions + IAM roles + Lambda Layer (shared utilities)
################################################################################

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  lambda_runtime = "python3.12"
  lambda_timeout = 30
  analyze_timeout = 120    # Textract + Rekognition can take up to 2 minutes
  layer_path     = "${path.module}/../../../../layers/common"
  lambdas_path   = "${path.module}/../../../../lambdas"
}

################################################################################
# Lambda Layer — shared utilities (utils.py)
################################################################################

data "archive_file" "layer" {
  type        = "zip"
  source_dir  = "${local.layer_path}"
  output_path = "${path.module}/.builds/layer.zip"
}

resource "aws_lambda_layer_version" "common" {
  layer_name          = "${var.name_prefix}-common-utils"
  filename            = data.archive_file.layer.output_path
  source_code_hash    = data.archive_file.layer.output_base64sha256
  compatible_runtimes = [local.lambda_runtime]
  description         = "Shared utilities: response helpers, DynamoDB client, validators"
}

################################################################################
# IAM — Base Lambda execution role
################################################################################

resource "aws_iam_role" "lambda_base" {
  name = "${var.name_prefix}-lambda-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "basic_execution" {
  role       = aws_iam_role.lambda_base.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "xray" {
  role       = aws_iam_role.lambda_base.name
  policy_arn = "arn:aws:iam::aws:policy/AWSXRayDaemonWriteAccess"
}

resource "aws_iam_role_policy" "lambda_permissions" {
  name = "${var.name_prefix}-lambda-policy"
  role = aws_iam_role.lambda_base.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "S3Access"
        Effect = "Allow"
        Action = [
          "s3:GetObject", "s3:PutObject", "s3:DeleteObject",
          "s3:HeadObject", "s3:GetObjectVersion"
        ]
        Resource = "${var.s3_bucket_arn}/uploads/*"
      },
      {
        Sid    = "S3Presign"
        Effect = "Allow"
        Action = ["s3:PutObject"]
        Resource = "${var.s3_bucket_arn}/*"
      },
      {
        Sid    = "DynamoDBAccess"
        Effect = "Allow"
        Action = [
          "dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:UpdateItem",
          "dynamodb:DeleteItem", "dynamodb:Scan", "dynamodb:Query"
        ]
        Resource = [
          var.dynamodb_arn,
          "${var.dynamodb_arn}/index/*"    # Allow GSI queries
        ]
      },
      {
        Sid      = "TextractAccess"
        Effect   = "Allow"
        Action   = ["textract:DetectDocumentText", "textract:AnalyzeDocument"]
        Resource = "*"    # Textract doesn't support resource-level permissions
      },
      {
        Sid      = "RekognitionAccess"
        Effect   = "Allow"
        Action   = [
          "rekognition:DetectLabels",
          "rekognition:DetectModerationLabels",
          "rekognition:DetectText"
        ]
        Resource = "*"    # Rekognition doesn't support resource-level permissions
      },
      {
        Sid      = "SNSPublish"
        Effect   = "Allow"
        Action   = ["sns:Publish"]
        Resource = var.sns_topic_arn
      }
    ]
  })
}

################################################################################
# Helper: zip each Lambda function
################################################################################

data "archive_file" "upload_handler" {
  type        = "zip"
  source_file = "${local.lambdas_path}/upload_handler/handler.py"
  output_path = "${path.module}/.builds/upload_handler.zip"
}

data "archive_file" "analyze_handler" {
  type        = "zip"
  source_file = "${local.lambdas_path}/analyze_handler/handler.py"
  output_path = "${path.module}/.builds/analyze_handler.zip"
}

data "archive_file" "list_handler" {
  type        = "zip"
  source_file = "${local.lambdas_path}/list_handler/handler.py"
  output_path = "${path.module}/.builds/list_handler.zip"
}

data "archive_file" "delete_handler" {
  type        = "zip"
  source_file = "${local.lambdas_path}/delete_handler/handler.py"
  output_path = "${path.module}/.builds/delete_handler.zip"
}

################################################################################
# Common Lambda environment variables
################################################################################

locals {
  common_env = {
    DYNAMODB_TABLE  = var.dynamodb_table
    S3_BUCKET       = var.s3_bucket_name
    SNS_TOPIC_ARN   = var.sns_topic_arn
    ENVIRONMENT     = var.environment
    LOG_LEVEL       = var.environment == "prod" ? "WARNING" : "INFO"
  }
}

################################################################################
# Lambda: upload_handler
################################################################################

resource "aws_lambda_function" "upload_handler" {
  function_name    = "${var.name_prefix}-upload-handler"
  role             = aws_iam_role.lambda_base.arn
  handler          = "handler.lambda_handler"
  runtime          = local.lambda_runtime
  timeout          = local.lambda_timeout
  memory_size      = 256

  filename         = data.archive_file.upload_handler.output_path
  source_code_hash = data.archive_file.upload_handler.output_base64sha256

  layers = [aws_lambda_layer_version.common.arn]

  environment {
    variables = merge(local.common_env, {
      PRESIGNED_URL_EXPIRY = "300"
      TTL_SECONDS          = "7776000"    # 90 days
    })
  }

  tracing_config { mode = "Active" }   # X-Ray tracing

  tags = var.tags
}

################################################################################
# Lambda: analyze_handler
################################################################################

resource "aws_lambda_function" "analyze_handler" {
  function_name    = "${var.name_prefix}-analyze-handler"
  role             = aws_iam_role.lambda_base.arn
  handler          = "handler.lambda_handler"
  runtime          = local.lambda_runtime
  timeout          = local.analyze_timeout
  memory_size      = 512    # More memory for AI processing

  filename         = data.archive_file.analyze_handler.output_path
  source_code_hash = data.archive_file.analyze_handler.output_base64sha256

  layers = [aws_lambda_layer_version.common.arn]

  environment {
    variables = merge(local.common_env, {
      MAX_REKOGNITION_LABELS = "20"
      MIN_CONFIDENCE         = "70.0"
    })
  }

  tracing_config { mode = "Active" }

  tags = var.tags
}

################################################################################
# Lambda: list_handler
################################################################################

resource "aws_lambda_function" "list_handler" {
  function_name    = "${var.name_prefix}-list-handler"
  role             = aws_iam_role.lambda_base.arn
  handler          = "handler.lambda_handler"
  runtime          = local.lambda_runtime
  timeout          = local.lambda_timeout
  memory_size      = 256

  filename         = data.archive_file.list_handler.output_path
  source_code_hash = data.archive_file.list_handler.output_base64sha256

  layers = [aws_lambda_layer_version.common.arn]

  environment { variables = local.common_env }

  tracing_config { mode = "Active" }

  tags = var.tags
}

################################################################################
# Lambda: delete_handler
################################################################################

resource "aws_lambda_function" "delete_handler" {
  function_name    = "${var.name_prefix}-delete-handler"
  role             = aws_iam_role.lambda_base.arn
  handler          = "handler.lambda_handler"
  runtime          = local.lambda_runtime
  timeout          = local.lambda_timeout
  memory_size      = 256

  filename         = data.archive_file.delete_handler.output_path
  source_code_hash = data.archive_file.delete_handler.output_base64sha256

  layers = [aws_lambda_layer_version.common.arn]

  environment { variables = local.common_env }

  tracing_config { mode = "Active" }

  tags = var.tags
}
