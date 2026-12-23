data "archive_file" "ingestion" {
  type        = "zip"
  source_file = "${path.module}/../../lambdas/youtube_api_integstion/lambda_function.py"
  output_path = "${path.module}/.build/ingestion.zip"
}

data "archive_file" "reference" {
  type        = "zip"
  source_file = "${path.module}/../../lambdas/json_to_parquet/lambda_function.py"
  output_path = "${path.module}/.build/reference.zip"
}

data "archive_file" "data_quality" {
  type        = "zip"
  source_file = "${path.module}/../../data_quality/dq_lambda.py"
  output_path = "${path.module}/.build/data-quality.zip"
}

resource "aws_lambda_function" "ingestion" {
  function_name    = "${var.project_name}-youtube-ingestion-${var.environment}"
  role             = aws_iam_role.lambda.arn
  filename         = data.archive_file.ingestion.output_path
  source_code_hash = data.archive_file.ingestion.output_base64sha256
  handler          = "lambda_function.lambda_handler"
  runtime          = "python3.12"
  memory_size      = 512
  timeout          = 300
  ephemeral_storage { size = 1024 }

  environment {
    variables = {
      YOUTUBE_API_KEY     = var.youtube_api_key
      S3_BUCKET_BRONZE    = aws_s3_bucket.pipeline["bronze"].bucket
      YOUTUBE_REGIONS     = join(",", var.youtube_regions)
      SNS_ALERT_TOPIC_ARN = aws_sns_topic.alerts.arn
    }
  }

  depends_on = [aws_iam_role_policy_attachment.lambda_basic, aws_iam_role_policy.lambda_pipeline]
}

resource "aws_lambda_function" "reference" {
  function_name    = "${var.project_name}-json-to-parquet-${var.environment}"
  role             = aws_iam_role.lambda.arn
  filename         = data.archive_file.reference.output_path
  source_code_hash = data.archive_file.reference.output_base64sha256
  handler          = "lambda_function.lambda_handler"
  runtime          = "python3.12"
  memory_size      = 512
  timeout          = 300
  layers           = var.lambda_layer_arns
  ephemeral_storage { size = 1024 }

  environment {
    variables = {
      S3_BUCKET_SILVER     = aws_s3_bucket.pipeline["silver"].bucket
      GLUE_DB_SILVER       = aws_glue_catalog_database.pipeline["silver"].name
      GLUE_TABLE_REFERENCE = "clean_reference_data"
      SNS_ALERT_TOPIC_ARN  = aws_sns_topic.alerts.arn
    }
  }

  lifecycle {
    precondition {
      condition     = length(var.lambda_layer_arns) > 0
      error_message = "Set lambda_layer_arns to an AWS SDK for pandas layer compatible with Python 3.12 and x86_64."
    }
  }
  depends_on = [aws_iam_role_policy_attachment.lambda_basic, aws_iam_role_policy.lambda_pipeline]
}

resource "aws_lambda_function" "data_quality" {
  function_name    = "${var.project_name}-data-quality-${var.environment}"
  role             = aws_iam_role.lambda.arn
  filename         = data.archive_file.data_quality.output_path
  source_code_hash = data.archive_file.data_quality.output_base64sha256
  handler          = "dq_lambda.lambda_handler"
  runtime          = "python3.12"
  memory_size      = 512
  timeout          = 300
  layers           = var.lambda_layer_arns
  ephemeral_storage { size = 1024 }

  environment {
    variables = {
      SNS_ALERT_TOPIC_ARN = aws_sns_topic.alerts.arn
      ATHENA_RESULTS_S3   = "s3://${aws_s3_bucket.pipeline["script"].bucket}/athena-results/data-quality/"
    }
  }

  lifecycle {
    precondition {
      condition     = length(var.lambda_layer_arns) > 0
      error_message = "Set lambda_layer_arns to an AWS SDK for pandas layer compatible with Python 3.12 and x86_64."
    }
  }

  depends_on = [aws_iam_role_policy_attachment.lambda_basic, aws_iam_role_policy.lambda_pipeline]
}

resource "aws_lambda_permission" "bronze_reference" {
  statement_id   = "AllowBronzeReferenceEvents"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.reference.function_name
  principal      = "s3.amazonaws.com"
  source_arn     = aws_s3_bucket.pipeline["bronze"].arn
  source_account = data.aws_caller_identity.current.account_id
}

resource "aws_s3_bucket_notification" "bronze_reference" {
  bucket = aws_s3_bucket.pipeline["bronze"].id

  lambda_function {
    lambda_function_arn = aws_lambda_function.reference.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "youtube/raw_statistics_reference_data/"
    filter_suffix       = ".json"
  }

  depends_on = [aws_lambda_permission.bronze_reference]
}
