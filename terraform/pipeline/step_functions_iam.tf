data "aws_iam_policy_document" "step_functions_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["states.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "step_functions" {
  name               = "${var.project_name}-step-functions-role-${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.step_functions_trust.json
}

# AWS-managed permissions for Step Functions X-Ray tracing.
resource "aws_iam_role_policy_attachment" "step_functions_xray" {
  role       = aws_iam_role.step_functions.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AWSXRayDaemonWriteAccess"
}

resource "aws_iam_role_policy" "step_functions_pipeline" {
  name = "${var.project_name}-step-functions-access-${var.environment}"
  role = aws_iam_role.step_functions.id
  policy = templatefile("${path.module}/../../iam_permission/yt-data-pipeline-orchestrator-access.json", {
    lambda_resources = jsonencode([aws_lambda_function.ingestion.arn, aws_lambda_function.reference.arn, aws_lambda_function.data_quality.arn])
    glue_resources   = jsonencode([aws_glue_job.bronze_to_silver.arn, aws_glue_job.silver_to_gold.arn])
    sns_resource     = jsonencode(aws_sns_topic.alerts.arn)
  })
}
