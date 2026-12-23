variable "aws_region" {
  description = "AWS region where the pipeline is deployed."
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "Deployment environment suffix used in resource names."
  type        = string
  default     = "dev"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.environment))
    error_message = "environment may contain lowercase letters, digits, and hyphens only."
  }
}

variable "project_name" {
  description = "Base name for all pipeline resources."
  type        = string
  default     = "yt-data-pipeline"
}

variable "silver_statistics_table_name" {
  description = "Name the Bronze-to-Silver job will create or update in the Silver Glue catalog."
  type        = string
  default     = "clean_statistics"
}

variable "youtube_api_key" {
  description = "YouTube Data API v3 key supplied to the ingestion Lambda. Prefer TF_VAR_youtube_api_key or a secrets manager integration in CI."
  type        = string
  sensitive   = true
}

variable "youtube_regions" {
  description = "Region codes queried by the YouTube API."
  type        = list(string)
  default     = ["US", "GB", "CA", "DE", "FR", "IN", "JP", "KR", "MX", "RU"]
}

variable "alert_email" {
  description = "Optional email address for SNS alerts. Confirm the subscription email after apply."
  type        = string
  default     = null
  nullable    = true
}

variable "schedule_expression" {
  description = "EventBridge schedule used to start the state machine."
  type        = string
  default     = "rate(6 hours)"
}

variable "lambda_layer_arns" {
  description = "Optional Lambda layer ARNs containing pandas and awswrangler for the reference and DQ functions."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Additional tags to add to every supported resource."
  type        = map(string)
  default     = {}
}
