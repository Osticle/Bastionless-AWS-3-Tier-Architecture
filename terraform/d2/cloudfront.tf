resource "aws_cloudfront_origin_access_control" "oac" {
  count = var.create_phase3_prereqs || var.create_s3_cloudfront ? 1 : 0

  name                              = "${var.project_name}-cf-oac"
  description                       = "OAC for Frontend and Media S3 origins"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_function" "spa_rewrite" {
  count = var.create_phase3_prereqs || var.create_s3_cloudfront ? 1 : 0

  name    = "${var.project_name}-spa-rewrite"
  runtime = "cloudfront-js-2.0"
  comment = "Rewrite extensionless React Router paths to /index.html"
  publish = true

  code = <<-EOF
    function handler(event) {
      var request = event.request;
      var uri = request.uri;

      // Rewrite extensionless React Router paths (/, /find, /post, /find/details/1) to /index.html.
      // Static asset requests with a file extension (.js, .css, .png, .ico, .json) pass through to S3.
      if (uri === "/" || !/\.[^/]+$/.test(uri)) {
        request.uri = "/index.html";
      }

      return request;
    }
  EOF
}

data "aws_cloudfront_cache_policy" "caching_optimized" {
  count = var.create_s3_cloudfront ? 1 : 0

  name = "Managed-CachingOptimized"
}

data "aws_cloudfront_cache_policy" "caching_disabled" {
  count = var.create_s3_cloudfront ? 1 : 0

  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_origin_request_policy" "all_viewer_except_host" {
  count = var.create_s3_cloudfront ? 1 : 0

  name = "Managed-AllViewerExceptHostHeader"
}

locals {
  alb_origin_domain = var.create_alb_asg ? aws_lb.app_alb[0].dns_name : var.alb_origin_domain_name
}

resource "aws_cloudfront_distribution" "main" {
  count = var.create_s3_cloudfront ? 1 : 0

  enabled             = true
  default_root_object = "index.html"
  price_class         = var.cloudfront_price_class
  comment             = "${var.project_name}-cloudfront"

  origin {
    origin_id                = "${var.project_name}-frontend-s3"
    domain_name              = aws_s3_bucket.frontend[0].bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.oac[0].id
  }

  origin {
    origin_id                = "${var.project_name}-media-s3"
    domain_name              = aws_s3_bucket.media[0].bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.oac[0].id
  }

  origin {
    origin_id   = "${var.project_name}-alb"
    domain_name = local.alb_origin_domain

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "http-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }

    custom_header {
      name  = "X-Origin-Verify"
      value = var.origin_verify_secret
    }
  }

  ordered_cache_behavior {
    path_pattern           = "/files/*"
    target_origin_id       = "${var.project_name}-media-s3"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.caching_optimized[0].id
    viewer_protocol_policy = "redirect-to-https"
    compress               = true
  }

  ordered_cache_behavior {
    path_pattern             = "/item*"
    target_origin_id         = "${var.project_name}-alb"
    allowed_methods          = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
    cached_methods           = ["GET", "HEAD"]
    cache_policy_id          = data.aws_cloudfront_cache_policy.caching_disabled[0].id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.all_viewer_except_host[0].id
    viewer_protocol_policy   = "redirect-to-https"
    compress                 = true
  }

  ordered_cache_behavior {
    path_pattern             = "/health*"
    target_origin_id         = "${var.project_name}-alb"
    allowed_methods          = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
    cached_methods           = ["GET", "HEAD"]
    cache_policy_id          = data.aws_cloudfront_cache_policy.caching_disabled[0].id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.all_viewer_except_host[0].id
    viewer_protocol_policy   = "redirect-to-https"
    compress                 = true
  }

  default_cache_behavior {
    target_origin_id       = "${var.project_name}-frontend-s3"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.caching_optimized[0].id
    viewer_protocol_policy = "redirect-to-https"
    compress               = true

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.spa_rewrite[0].arn
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }

  tags = {
    Name = "${var.project_name}-cloudfront"
  }

  lifecycle {
    precondition {
      condition     = local.alb_origin_domain != ""
      error_message = "alb_origin_domain_name must be set when create_s3_cloudfront = true and create_alb_asg = false."
    }
  }
}
