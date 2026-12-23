resource "aws_s3_bucket" "website" { bucket_prefix = "${local.name}-web-" }
resource "aws_s3_bucket_public_access_block" "website" {
  bucket                  = aws_s3_bucket.website.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
resource "aws_cloudfront_origin_access_control" "website" {
  name                              = "${local.name}-oac"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}
resource "aws_cloudfront_distribution" "website" {
  enabled             = true
  default_root_object = "index.html"
  origin {
    domain_name              = aws_s3_bucket.website.bucket_regional_domain_name
    origin_id                = "website"
    origin_access_control_id = aws_cloudfront_origin_access_control.website.id
  }
  default_cache_behavior {
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD"]
    target_origin_id       = "website"
    viewer_protocol_policy = "redirect-to-https"
    compress               = true
    forwarded_values {
      query_string = false
      cookies { forward = "none" }
    }
  }
  restrictions {
    geo_restriction { restriction_type = "none" }
  }
  viewer_certificate { cloudfront_default_certificate = true }
}
resource "aws_s3_bucket_policy" "website" {
  bucket = aws_s3_bucket.website.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Principal = { Service = "cloudfront.amazonaws.com" }, Action = "s3:GetObject", Resource = "${aws_s3_bucket.website.arn}/*", Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.website.arn } } }] })
}
resource "aws_s3_object" "assets" {
  for_each      = local.assets
  bucket        = aws_s3_bucket.website.id
  key           = each.value
  source        = "${local.source_dir}/${each.value}"
  etag          = filemd5("${local.source_dir}/${each.value}")
  content_type  = lookup({ html = "text/html", js = "application/javascript", css = "text/css", svg = "image/svg+xml", png = "image/png", json = "application/json" }, lower(element(reverse(split(".", each.value)), 0)), "application/octet-stream")
  cache_control = each.value == "index.html" ? "no-cache" : "public, max-age=31536000, immutable"
}
resource "aws_s3_object" "runtime" {
  bucket        = aws_s3_bucket.website.id
  key           = "runtime-config.js"
  content       = "window.__DASHBOARD_CONFIG__ = ${jsonencode({ apiUrl = "${aws_apigatewayv2_api.api.api_endpoint}/api" })};"
  content_type  = "application/javascript"
  cache_control = "no-cache"
}
