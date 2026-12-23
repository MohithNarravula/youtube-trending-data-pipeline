resource "aws_glue_catalog_database" "pipeline" {
  for_each = local.databases
  name     = each.value
}

resource "aws_glue_crawler" "bronze" {
  name          = "${var.project_name}-bronze-crawler-${var.environment}"
  database_name = aws_glue_catalog_database.pipeline["bronze"].name
  role          = aws_iam_role.glue.arn

  # Group compatible historical files under each dataset path; live files use date folders.
  configuration = jsonencode({
    Version = 1.0
    Grouping = {
      TableGroupingPolicy = "CombineCompatibleSchemas"
    }
  })

  s3_target {
    path       = "s3://${aws_s3_bucket.pipeline["bronze"].bucket}/youtube/raw_statistics/"
    exclusions = ["**/date=*/**"]
  }

  s3_target {
    path       = "s3://${aws_s3_bucket.pipeline["bronze"].bucket}/youtube/raw_statistics_reference_data/"
    exclusions = ["**/date=*/**"]
  }

  depends_on = [
    aws_iam_role_policy_attachment.glue_service,
    aws_iam_role_policy.glue_pipeline
  ]
}

resource "aws_s3_object" "bronze_to_silver_script" {
  bucket = aws_s3_bucket.pipeline["script"].id
  key    = "glue_scripts/bronze_to_silver_statistics.py"
  source = "${path.module}/../../glue_jobs/bronze_to_silver_statistics.py"
  etag   = filemd5("${path.module}/../../glue_jobs/bronze_to_silver_statistics.py")
}

locals {
  # The inventory is optional; these defaults match the current pipeline tables.
  glue_table_inventory    = try(jsondecode(regex("(?s)```json\\s*(\\{.*?\\})\\s*```", file("${path.module}/../../scripts/glue-tables.md"))[0]), {})
  bronze_statistics_table = try(trimspace(local.glue_table_inventory.bronze_statistics_table) != "" ? local.glue_table_inventory.bronze_statistics_table : "raw_statistics", "raw_statistics")
  silver_statistics_table = try(trimspace(local.glue_table_inventory.silver_statistics_table) != "" ? local.glue_table_inventory.silver_statistics_table : "clean_statistics", "clean_statistics")
}

resource "aws_glue_job" "bronze_to_silver" {
  name              = "${var.project_name}-bronze-to-silver-${var.environment}"
  role_arn          = aws_iam_role.glue.arn
  glue_version      = "4.0"
  worker_type       = "G.1X"
  number_of_workers = 2

  command {
    name            = "glueetl"
    python_version  = "3"
    script_location = "s3://${aws_s3_bucket.pipeline["script"].bucket}/${aws_s3_object.bronze_to_silver_script.key}"
  }

  default_arguments = {
    "--job-language"            = "python"
    "--enable-glue-datacatalog" = "true"
    "--TempDir"                 = "s3://${aws_s3_bucket.pipeline["script"].bucket}/glue_scripts/temp/"
    "--bronze_database"         = aws_glue_catalog_database.pipeline["bronze"].name
    "--bronze_table"            = local.bronze_statistics_table
    "--silver_bucket"           = aws_s3_bucket.pipeline["silver"].bucket
    "--silver_database"         = aws_glue_catalog_database.pipeline["silver"].name
    "--silver_table"            = local.silver_statistics_table
  }

  depends_on = [aws_iam_role_policy_attachment.glue_service, aws_iam_role_policy.glue_pipeline]
}

resource "aws_s3_object" "silver_to_gold_script" {
  bucket = aws_s3_bucket.pipeline["script"].id
  key    = "glue_scripts/silver_to_gold_analytics.py"
  source = "${path.module}/../../glue_jobs/silver_to_gold_analytics.py"
  etag   = filemd5("${path.module}/../../glue_jobs/silver_to_gold_analytics.py")
}

resource "aws_glue_job" "silver_to_gold" {
  name              = "${var.project_name}-silver-to-gold-${var.environment}"
  role_arn          = aws_iam_role.glue.arn
  glue_version      = "4.0"
  worker_type       = "G.1X"
  number_of_workers = 2

  command {
    name            = "glueetl"
    python_version  = "3"
    script_location = "s3://${aws_s3_bucket.pipeline["script"].bucket}/${aws_s3_object.silver_to_gold_script.key}"
  }

  default_arguments = {
    "--job-language"            = "python"
    "--enable-glue-datacatalog" = "true"
    "--TempDir"                 = "s3://${aws_s3_bucket.pipeline["script"].bucket}/glue_scripts/temp/"
    "--silver_database"         = aws_glue_catalog_database.pipeline["silver"].name
    "--gold_bucket"             = aws_s3_bucket.pipeline["gold"].bucket
    "--gold_database"           = aws_glue_catalog_database.pipeline["gold"].name
  }

  depends_on = [aws_iam_role_policy_attachment.glue_service, aws_iam_role_policy.glue_pipeline]
}
