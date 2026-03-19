variable "name_prefix"     { type = string }
variable "s3_bucket_name" { type = string }
variable "s3_bucket_arn"  { type = string }
variable "dynamodb_table" { type = string }
variable "dynamodb_arn"   { type = string }
variable "sns_topic_arn"  { type = string }
variable "environment"    { type = string }
variable "tags" {
  type    = map(string)
  default = {}
}
