data "aws_partition" "current" {}

data "aws_iam_policy_document" "lambda_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  name               = "${var.project_name}-lambda-role-${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy_attachment" "lambda_basic" {
  role       = aws_iam_role.lambda.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "lambda_pipeline" {
  name = "s3_lambda_yt_pipeline_policy"
  role = aws_iam_role.lambda.id
  policy = templatefile("${path.module}/../../iam_permission/yt-data-pipeline-lambda-access.json", {
    s3_bucket_resources = jsonencode([
      aws_s3_bucket.pipeline["bronze"].arn,
      aws_s3_bucket.pipeline["silver"].arn,
      aws_s3_bucket.pipeline["script"].arn
    ])
    s3_object_resources = jsonencode([
      "${aws_s3_bucket.pipeline["bronze"].arn}/*",
      "${aws_s3_bucket.pipeline["silver"].arn}/*"
    ])
    silver_reference_objects = jsonencode("${aws_s3_bucket.pipeline["silver"].arn}/youtube/reference_data/*")
    athena_result_objects    = jsonencode("${aws_s3_bucket.pipeline["script"].arn}/athena-results/data-quality/*")
    sns_resource             = jsonencode(aws_sns_topic.alerts.arn)
  })
}

data "aws_iam_policy_document" "glue_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["glue.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "glue" {
  name               = "${var.project_name}-glue-role-${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.glue_trust.json
}

resource "aws_iam_role_policy_attachment" "glue_service" {
  role       = aws_iam_role.glue.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSGlueServiceRole"
}

resource "aws_iam_role_policy" "glue_pipeline" {
  name = "yt_data_pipeline_glue_policy"
  role = aws_iam_role.glue.id
  policy = templatefile("${path.module}/../../iam_permission/yt-data-pipeline-glue-access.json", {
    s3_resources = jsonencode(concat(
      [for bucket in aws_s3_bucket.pipeline : bucket.arn],
      [for bucket in aws_s3_bucket.pipeline : "${bucket.arn}/*"]
    ))
  })
}
