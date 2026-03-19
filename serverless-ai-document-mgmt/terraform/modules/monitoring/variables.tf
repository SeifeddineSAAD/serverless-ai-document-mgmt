variable "name_prefix"           { type = string }
variable "alarm_email"           { type = string }
variable "upload_function_name"  { type = string }
variable "analyze_function_name" { type = string }
variable "list_function_name"    { type = string }
variable "delete_function_name"  { type = string }
variable "api_id"                { type = string }
variable "dynamodb_table"        { type = string }
variable "tags" {
  type    = map(string)
  default = {}
}
