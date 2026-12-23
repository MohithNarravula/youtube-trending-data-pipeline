locals {
  name       = "${var.project_name}-dashboard-${var.environment}"
  gold_name  = "${var.project_name}-${var.environment}-gold-${data.aws_caller_identity.current.account_id}-${var.aws_region}"
  source_dir = "${path.module}/../../frontend/dist"
  assets     = fileset(local.source_dir, "**")
}

data "archive_file" "analytics" {
  type        = "zip"
  source_file = "${path.module}/../../backend/analytics_api/json_api.py"
  output_path = "${path.module}/analytics-api.zip"
}


data "aws_iam_policy_document" "lambda_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}
resource "aws_iam_role" "api" {
  for_each           = toset(["analytics"])
  name               = "${local.name}-${each.key}-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}
resource "aws_iam_role_policy_attachment" "logs" {
  for_each   = aws_iam_role.api
  role       = each.value.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}
resource "aws_iam_role_policy" "analytics" {
  role = aws_iam_role.api["analytics"].id
  name = "${local.name}-gold-read"
  policy = templatefile("${path.module}/../../iam_permission/dashboard-gold-read-policy.json", {
    gold_bucket_arn          = jsonencode("arn:${data.aws_partition.current.partition}:s3:::${local.gold_name}")
    gold_summary_objects_arn = jsonencode("arn:${data.aws_partition.current.partition}:s3:::${local.gold_name}/youtube/dashboard_summaries/*")
  })
}

resource "aws_lambda_function" "analytics" {
  function_name    = "${local.name}-analytics"
  role             = aws_iam_role.api["analytics"].arn
  handler          = "json_api.handler"
  runtime          = "python3.12"
  filename         = data.archive_file.analytics.output_path
  source_code_hash = data.archive_file.analytics.output_base64sha256
  timeout          = 30
  environment { variables = { GOLD_BUCKET = local.gold_name } }
}






resource "aws_apigatewayv2_api" "api" {
  name          = local.name
  protocol_type = "HTTP"
  cors_configuration {
    allow_origins = ["*"]
    allow_methods = ["GET", "OPTIONS"]
    allow_headers = ["content-type"]
  }
}

resource "aws_apigatewayv2_integration" "analytics" {
  api_id                 = aws_apigatewayv2_api.api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.analytics.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "analytics" {
  api_id    = aws_apigatewayv2_api.api.id
  route_key = "GET /api/dashboard"
  target    = "integrations/${aws_apigatewayv2_integration.analytics.id}"
}


resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.api.id
  name        = "$default"
  auto_deploy = true
}
resource "aws_lambda_permission" "api" {
  for_each      = { analytics = aws_lambda_function.analytics.function_name }
  statement_id  = "AllowDashboardApi"
  action        = "lambda:InvokeFunction"
  function_name = each.value
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.api.execution_arn}/*/*"
}
