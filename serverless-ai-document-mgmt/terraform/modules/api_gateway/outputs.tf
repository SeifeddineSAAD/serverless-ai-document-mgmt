output "api_id"       { value = aws_api_gateway_rest_api.main.id }
output "api_url"      { value = aws_api_gateway_stage.main.invoke_url }
output "api_key_id"   { value = aws_api_gateway_api_key.main.id }
output "stage_name"   { value = aws_api_gateway_stage.main.stage_name }
