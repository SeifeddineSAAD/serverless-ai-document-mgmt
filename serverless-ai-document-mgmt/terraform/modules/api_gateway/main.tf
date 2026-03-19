################################################################################
# Module: API Gateway — REST API with API Key auth + usage plan
################################################################################

resource "aws_api_gateway_rest_api" "main" {
  name        = "${var.name_prefix}-api"
  description = "Serverless AI Document Management API"

  endpoint_configuration { types = ["REGIONAL"] }

  tags = var.tags
}

# ── /documents resource ───────────────────────────────────────
resource "aws_api_gateway_resource" "documents" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_rest_api.main.root_resource_id
  path_part   = "documents"
}

# ── /documents/{id} resource ──────────────────────────────────
resource "aws_api_gateway_resource" "document_id" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_resource.documents.id
  path_part   = "{id}"
}

# ── Helper: create method + integration + permission ──────────
locals {
  integrations = [
    {
      resource_id   = aws_api_gateway_resource.documents.id
      http_method   = "POST"
      lambda_arn    = var.upload_lambda_arn
      lambda_name   = var.upload_lambda_name
      statement_id  = "AllowAPIGWUpload"
    },
    {
      resource_id   = aws_api_gateway_resource.documents.id
      http_method   = "GET"
      lambda_arn    = var.list_lambda_arn
      lambda_name   = var.list_lambda_name
      statement_id  = "AllowAPIGWList"
    },
    {
      resource_id   = aws_api_gateway_resource.document_id.id
      http_method   = "GET"
      lambda_arn    = var.list_lambda_arn
      lambda_name   = var.list_lambda_name
      statement_id  = "AllowAPIGWGetOne"
    },
    {
      resource_id   = aws_api_gateway_resource.document_id.id
      http_method   = "DELETE"
      lambda_arn    = var.delete_lambda_arn
      lambda_name   = var.delete_lambda_name
      statement_id  = "AllowAPIGWDelete"
    },
  ]
}

# Methods
resource "aws_api_gateway_method" "methods" {
  for_each = { for i in local.integrations : "${i.http_method}-${i.statement_id}" => i }

  rest_api_id      = aws_api_gateway_rest_api.main.id
  resource_id      = each.value.resource_id
  http_method      = each.value.http_method
  authorization    = "NONE"
  api_key_required = true
}

# Lambda integrations
resource "aws_api_gateway_integration" "integrations" {
  for_each = { for i in local.integrations : "${i.http_method}-${i.statement_id}" => i }

  rest_api_id             = aws_api_gateway_rest_api.main.id
  resource_id             = each.value.resource_id
  http_method             = aws_api_gateway_method.methods[each.key].http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = "arn:aws:apigateway:${data.aws_region.current.name}:lambda:path/2015-03-31/functions/${each.value.lambda_arn}/invocations"
}

# Lambda permissions
resource "aws_lambda_permission" "apigw" {
  for_each = { for i in local.integrations : i.statement_id => i }

  statement_id  = each.value.statement_id
  action        = "lambda:InvokeFunction"
  function_name = each.value.lambda_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.main.execution_arn}/*"
}

# ── Deployment + Stage ────────────────────────────────────────
resource "aws_api_gateway_deployment" "main" {
  rest_api_id = aws_api_gateway_rest_api.main.id

  depends_on = [
    aws_api_gateway_integration.integrations,
    aws_api_gateway_method.methods,
  ]

  lifecycle { create_before_destroy = true }
}

resource "aws_api_gateway_stage" "main" {
  deployment_id = aws_api_gateway_deployment.main.id
  rest_api_id   = aws_api_gateway_rest_api.main.id
  stage_name    = var.environment

  xray_tracing_enabled = true

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.api_logs.arn
    format = jsonencode({
      requestId      = "$context.requestId"
      ip             = "$context.identity.sourceIp"
      method         = "$context.httpMethod"
      path           = "$context.path"
      status         = "$context.status"
      responseLength = "$context.responseLength"
      duration       = "$context.responseLatency"
    })
  }

  tags = var.tags
}

# ── API Key + Usage Plan ──────────────────────────────────────
resource "aws_api_gateway_api_key" "main" {
  name    = "${var.name_prefix}-api-key"
  enabled = true
  tags    = var.tags
}

resource "aws_api_gateway_usage_plan" "main" {
  name = "${var.name_prefix}-usage-plan"

  api_stages {
    api_id = aws_api_gateway_rest_api.main.id
    stage  = aws_api_gateway_stage.main.stage_name
  }

  throttle_settings {
    burst_limit = 20
    rate_limit  = 10
  }

  quota_settings {
    limit  = 1000
    period = "DAY"
  }
}

resource "aws_api_gateway_usage_plan_key" "main" {
  key_id        = aws_api_gateway_api_key.main.id
  key_type      = "API_KEY"
  usage_plan_id = aws_api_gateway_usage_plan.main.id
}

resource "aws_cloudwatch_log_group" "api_logs" {
  name              = "/aws/api-gateway/${var.name_prefix}"
  retention_in_days = 14
  tags              = var.tags
}

data "aws_region" "current" {}
