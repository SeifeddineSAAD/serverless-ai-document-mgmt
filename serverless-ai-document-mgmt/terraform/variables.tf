################################################################################
# Variables — Serverless AI Document Management System
################################################################################

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "eu-west-1"
}

variable "project_name" {
  description = "Project name prefix"
  type        = string
  default     = "ai-docs"
}

variable "environment" {
  description = "Environment (dev / prod)"
  type        = string
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "Must be dev or prod."
  }
}

variable "alarm_email" {
  description = "Email for CloudWatch alarms and SNS notifications"
  type        = string
}
