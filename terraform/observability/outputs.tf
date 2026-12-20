output "instance_id" {
  description = "CloudWatch Agent EC2 instance ID."
  value       = aws_instance.watchman.id
}

output "public_dns" {
  description = "Public hostname of the deployment and CloudWatch Agent EC2 host."
  value       = aws_instance.watchman.public_dns
}

output "log_group_name" {
  description = "Backend log group."
  value       = aws_cloudwatch_log_group.backend.name
}

output "dashboard_name" {
  description = "CloudWatch operations dashboard."
  value       = aws_cloudwatch_dashboard.ops.dashboard_name
}

output "sns_topic_arn" {
  description = "Alarm notification topic."
  value       = aws_sns_topic.alarms.arn
}
