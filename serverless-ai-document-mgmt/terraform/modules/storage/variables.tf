variable "name_prefix"         { type = string }
variable "alarm_email"         { type = string }
variable "analyze_lambda_arn" {
  type    = string
  default = ""
}
variable "analyze_lambda_name" {
  type    = string
  default = ""
}
variable "tags" {
  type    = map(string)
  default = {}
}
