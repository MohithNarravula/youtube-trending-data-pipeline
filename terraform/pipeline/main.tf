data "aws_caller_identity" "current" {}

locals {
  name_prefix = "${var.project_name}-${var.environment}"
  buckets = {
    bronze = "${local.name_prefix}-bronze-${data.aws_caller_identity.current.account_id}-${var.aws_region}"
    silver = "${local.name_prefix}-silver-${data.aws_caller_identity.current.account_id}-${var.aws_region}"
    gold   = "${local.name_prefix}-gold-${data.aws_caller_identity.current.account_id}-${var.aws_region}"
    script = "${local.name_prefix}-scripts-${data.aws_caller_identity.current.account_id}-${var.aws_region}"
  }
  databases = {
    bronze = "yt_pipeline_bronze_${replace(var.environment, "-", "_")}"
    silver = "yt_pipeline_silver_${replace(var.environment, "-", "_")}"
    gold   = "yt_pipeline_gold_${replace(var.environment, "-", "_")}"
  }
}

resource "aws_s3_bucket" "pipeline" {
  for_each = local.buckets
  bucket   = each.value
}

# Rebuilt by Terraform whenever the managed bucket names change.
resource "local_file" "resource_inventory" {
  filename = "${path.module}/../../scripts/information.md"
  content = join("\n", concat(
    ["# Terraform-managed resources", "", "## S3 buckets"],
    [for name in sort(keys(aws_s3_bucket.pipeline)) : "\"${name}\" = \"${aws_s3_bucket.pipeline[name].bucket}\""],
    ["", "## IAM roles", "\"lambda_role\" = \"${aws_iam_role.lambda.name}\"", "\"glue_role\" = \"${aws_iam_role.glue.name}\"", "", "## SNS", "\"alerts_topic_arn\" = \"${aws_sns_topic.alerts.arn}\"", "", "## Glue databases"],
    [for name in sort(keys(aws_glue_catalog_database.pipeline)) : "\"${name}_database\" = \"${aws_glue_catalog_database.pipeline[name].name}\""],
    ["\"bronze_crawler\" = \"${aws_glue_crawler.bronze.name}\"", "\"bronze_to_silver_job\" = \"${aws_glue_job.bronze_to_silver.name}\"", "\"silver_to_gold_job\" = \"${aws_glue_job.silver_to_gold.name}\"", "", "## Lambda functions", "\"ingestion_lambda\" = \"${aws_lambda_function.ingestion.function_name}\"", "\"reference_lambda\" = \"${aws_lambda_function.reference.function_name}\"", "\"data_quality_lambda\" = \"${aws_lambda_function.data_quality.function_name}\"", "", "## Step Functions", "\"pipeline_state_machine_arn\" = \"${aws_sfn_state_machine.pipeline.arn}\"", "\"step_functions_role\" = \"${aws_iam_role.step_functions.name}\"", ""]
  ))
}

resource "aws_s3_bucket_public_access_block" "pipeline" {
  for_each                = aws_s3_bucket.pipeline
  bucket                  = each.value.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "pipeline" {
  for_each = aws_s3_bucket.pipeline
  bucket   = each.value.id

  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_versioning" "pipeline" {
  for_each = aws_s3_bucket.pipeline
  bucket   = each.value.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_lifecycle_configuration" "pipeline" {
  for_each = aws_s3_bucket.pipeline
  bucket   = each.value.id

  rule {
    id     = "archive-current-versions-after-90-days"
    status = "Enabled"

    filter {}

    transition {
      days          = 90
      storage_class = "DEEP_ARCHIVE"
    }
  }

  depends_on = [aws_s3_bucket_versioning.pipeline]
}

