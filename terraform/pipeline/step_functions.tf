resource "aws_sfn_state_machine" "pipeline" {
  name     = "${var.project_name}-orchestrator-${var.environment}"
  role_arn = aws_iam_role.step_functions.arn

  definition = templatefile("${path.module}/../../step_functions/pipeline_orchestation.json", {
    INGESTION_LAMBDA_ARN           = aws_lambda_function.ingestion.arn
    REFERENCE_TRANSFORM_LAMBDA_ARN = aws_lambda_function.reference.arn
    DATA_QUALITY_LAMBDA_ARN        = aws_lambda_function.data_quality.arn
    BRONZE_TO_SILVER_GLUE_JOB_NAME = aws_glue_job.bronze_to_silver.name
    SILVER_TO_GOLD_GLUE_JOB_NAME   = aws_glue_job.silver_to_gold.name
    BRONZE_GLUE_DATABASE_NAME      = aws_glue_catalog_database.pipeline["bronze"].name
    SILVER_GLUE_DATABASE_NAME      = aws_glue_catalog_database.pipeline["silver"].name
    GOLD_GLUE_DATABASE_NAME        = aws_glue_catalog_database.pipeline["gold"].name
    BRONZE_STATISTICS_TABLE_NAME   = local.bronze_statistics_table
    SILVER_STATISTICS_TABLE_NAME   = local.silver_statistics_table
    SILVER_REFERENCE_TABLE_NAME    = aws_lambda_function.reference.environment[0].variables["GLUE_TABLE_REFERENCE"]
    SILVER_S3_BUCKET_NAME          = aws_s3_bucket.pipeline["silver"].bucket
    GOLD_S3_BUCKET_NAME            = aws_s3_bucket.pipeline["gold"].bucket
    SNS_ALERT_TOPIC_ARN            = aws_sns_topic.alerts.arn
  })

  tracing_configuration { enabled = true }

  depends_on = [aws_iam_role_policy.step_functions_pipeline, aws_iam_role_policy_attachment.step_functions_xray]
}
