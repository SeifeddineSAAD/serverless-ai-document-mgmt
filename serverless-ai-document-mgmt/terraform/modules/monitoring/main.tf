################################################################################
# Module: Monitoring — CloudWatch Alarms + Dashboard + X-Ray
################################################################################

resource "aws_sns_topic" "alarms" {
  name = "${var.name_prefix}-alarms"
  tags = var.tags
}

resource "aws_sns_topic_subscription" "alarm_email" {
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

# ── Lambda Error Alarms ───────────────────────────────────────
resource "aws_cloudwatch_metric_alarm" "lambda_errors" {
  for_each = toset([
    var.upload_function_name,
    var.analyze_function_name,
    var.list_function_name,
    var.delete_function_name,
  ])

  alarm_name          = "${var.name_prefix}-lambda-errors-${each.key}"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  period              = 60
  statistic           = "Sum"
  threshold           = 3
  treat_missing_data  = "notBreaching"

  dimensions = { FunctionName = each.key }

  alarm_description = "Lambda ${each.key} has >= 3 errors in 1 minute"
  alarm_actions     = [aws_sns_topic.alarms.arn]
  tags              = var.tags
}

# ── Lambda Duration Alarm (analyze is the slow one) ──────────
resource "aws_cloudwatch_metric_alarm" "analyze_duration" {
  alarm_name          = "${var.name_prefix}-analyze-duration"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 2
  metric_name         = "Duration"
  namespace           = "AWS/Lambda"
  period              = 60
  statistic           = "Average"
  threshold           = 90000   # 90 seconds (timeout is 120s)

  dimensions = { FunctionName = var.analyze_function_name }

  alarm_description = "Analyze Lambda taking > 90s on average — risk of timeout"
  alarm_actions     = [aws_sns_topic.alarms.arn]
  tags              = var.tags
}

# ── API Gateway 5XX Alarm ─────────────────────────────────────
resource "aws_cloudwatch_metric_alarm" "api_5xx" {
  alarm_name          = "${var.name_prefix}-api-5xx"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  metric_name         = "5XXError"
  namespace           = "AWS/ApiGateway"
  period              = 60
  statistic           = "Sum"
  threshold           = 5

  dimensions = { ApiName = "${var.name_prefix}-api" }

  alarm_description = "API Gateway returned >= 5 server errors in 1 minute"
  alarm_actions     = [aws_sns_topic.alarms.arn]
  tags              = var.tags
}

# ── DynamoDB Alarm ────────────────────────────────────────────
resource "aws_cloudwatch_metric_alarm" "dynamodb_errors" {
  alarm_name          = "${var.name_prefix}-dynamodb-errors"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  metric_name         = "SystemErrors"
  namespace           = "AWS/DynamoDB"
  period              = 60
  statistic           = "Sum"
  threshold           = 1

  dimensions = { TableName = var.dynamodb_table }

  alarm_description = "DynamoDB system errors detected"
  alarm_actions     = [aws_sns_topic.alarms.arn]
  tags              = var.tags
}

# ── CloudWatch Dashboard ──────────────────────────────────────
resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "${var.name_prefix}-serverless"

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "text"
        x      = 0
        y      = 0
        width  = 24
        height = 1
        properties = {
          markdown = "# ${var.name_prefix} Serverless AI Document System"
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 1
        width  = 8
        height = 6
        properties = {
          title  = "Lambda Invocations"
          period = 60
          stat   = "Sum"
          metrics = [
            ["AWS/Lambda", "Invocations", "FunctionName", var.upload_function_name],
            ["AWS/Lambda", "Invocations", "FunctionName", var.analyze_function_name],
            ["AWS/Lambda", "Invocations", "FunctionName", var.list_function_name],
          ]
        }
      },
      {
        type   = "metric"
        x      = 8
        y      = 1
        width  = 8
        height = 6
        properties = {
          title  = "Lambda Errors"
          period = 60
          stat   = "Sum"
          metrics = [
            ["AWS/Lambda", "Errors", "FunctionName", var.upload_function_name],
            ["AWS/Lambda", "Errors", "FunctionName", var.analyze_function_name],
            ["AWS/Lambda", "Errors", "FunctionName", var.list_function_name],
          ]
        }
      },
      {
        type   = "metric"
        x      = 16
        y      = 1
        width  = 8
        height = 6
        properties = {
          title  = "Analyze Lambda Duration (ms)"
          period = 60
          stat   = "Average"
          metrics = [["AWS/Lambda", "Duration", "FunctionName", var.analyze_function_name]]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 7
        width  = 12
        height = 6
        properties = {
          title  = "API Gateway Requests & Errors"
          period = 60
          metrics = [
            ["AWS/ApiGateway", "Count",    "ApiName", "${var.name_prefix}-api", { stat = "Sum", label = "Total Requests" }],
            ["AWS/ApiGateway", "5XXError", "ApiName", "${var.name_prefix}-api", { stat = "Sum", label = "5XX Errors" }],
            ["AWS/ApiGateway", "4XXError", "ApiName", "${var.name_prefix}-api", { stat = "Sum", label = "4XX Errors" }],
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 7
        width  = 12
        height = 6
        properties = {
          title  = "DynamoDB Read/Write Capacity"
          period = 60
          stat   = "Sum"
          metrics = [
            ["AWS/DynamoDB", "ConsumedReadCapacityUnits",  "TableName", var.dynamodb_table],
            ["AWS/DynamoDB", "ConsumedWriteCapacityUnits", "TableName", var.dynamodb_table],
          ]
        }
      },
    ]
  })
}
