output "bucket_name"         { value = aws_s3_bucket.documents.bucket }
output "bucket_arn"          { value = aws_s3_bucket.documents.arn }
output "dynamodb_table_name" { value = aws_dynamodb_table.documents.name }
output "dynamodb_arn"        { value = aws_dynamodb_table.documents.arn }
output "sns_topic_arn"       { value = aws_sns_topic.notifications.arn }
