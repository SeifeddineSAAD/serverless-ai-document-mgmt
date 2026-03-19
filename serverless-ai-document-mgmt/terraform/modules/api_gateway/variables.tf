variable "name_prefix"        { type = string }
variable "environment"        { type = string }
variable "upload_lambda_arn"  { type = string }
variable "upload_lambda_name" { type = string }
variable "list_lambda_arn"    { type = string }
variable "list_lambda_name"   { type = string }
variable "delete_lambda_arn"  { type = string }
variable "delete_lambda_name" { type = string }
variable "tags" {
  type    = map(string)
  default = {}
}
