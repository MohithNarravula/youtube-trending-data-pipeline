output "bucket_names" {
  description = "Pipeline S3 bucket names by data layer."
  value       = local.buckets
}

output "bronze_bucket_name" {
  description = "Bucket for historical data uploads."
  value       = aws_s3_bucket.pipeline["bronze"].bucket
}

output "sns_topic_arn" {
  description = "ARN of the pipeline alerts topic."
  value       = aws_sns_topic.alerts.arn
}

output "bronze_to_silver_job_name" {
  description = "Name of the Bronze-to-Silver Glue job."
  value       = aws_glue_job.bronze_to_silver.name
}

output "state_machine_arn" {
  description = "ARN of the pipeline Step Functions state machine."
  value       = aws_sfn_state_machine.pipeline.arn
}
