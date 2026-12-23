output "website_url" { value = "https://${aws_cloudfront_distribution.website.domain_name}" }
output "api_url" { value = aws_apigatewayv2_api.api.api_endpoint }
