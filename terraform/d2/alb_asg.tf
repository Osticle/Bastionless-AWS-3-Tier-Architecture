resource "aws_lb_target_group" "app_tg" {
  count = var.create_alb_asg ? 1 : 0

  name                 = "${var.project_name}-tg"
  port                 = 8000
  protocol             = "HTTP"
  target_type          = "instance"
  vpc_id               = aws_vpc.main.id
  deregistration_delay = 30

  health_check {
    enabled             = true
    path                = "/health"
    port                = "traffic-port"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Name = "${var.project_name}-tg"
  }
}

resource "aws_lb" "app_alb" {
  count = var.create_alb_asg ? 1 : 0

  name                       = "${var.project_name}-alb"
  internal                   = false
  load_balancer_type         = "application"
  security_groups            = [aws_security_group.alb_sg.id]
  subnets                    = [aws_subnet.public_az1.id, aws_subnet.public_az2.id]
  enable_deletion_protection = false

  tags = {
    Name = "${var.project_name}-alb"
  }
}

resource "aws_lb_listener" "http" {
  count = var.create_alb_asg ? 1 : 0

  load_balancer_arn = aws_lb.app_alb[0].arn
  port              = 80
  protocol          = "HTTP"

  dynamic "default_action" {
    for_each = var.restrict_alb_to_cloudfront ? [1] : []
    content {
      type = "fixed-response"

      fixed_response {
        content_type = "text/plain"
        message_body = "Forbidden: Direct ALB access is disabled"
        status_code  = "403"
      }
    }
  }

  dynamic "default_action" {
    for_each = var.restrict_alb_to_cloudfront ? [] : [1]
    content {
      type             = "forward"
      target_group_arn = aws_lb_target_group.app_tg[0].arn
    }
  }
}

resource "aws_lb_listener_rule" "alb_origin_verify" {
  count = var.create_alb_asg && var.restrict_alb_to_cloudfront ? 1 : 0

  listener_arn = aws_lb_listener.http[0].arn
  priority     = 100

  condition {
    http_header {
      http_header_name = "X-Origin-Verify"
      values           = [var.origin_verify_secret]
    }
  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app_tg[0].arn
  }
}

resource "aws_launch_template" "backend" {
  count = var.create_alb_asg ? 1 : 0

  name                   = "${var.project_name}-backend-lt"
  image_id               = var.ec2_ami_id
  instance_type          = var.ec2_instance_type
  vpc_security_group_ids = [aws_security_group.ec2_sg.id]

  iam_instance_profile {
    name = aws_iam_instance_profile.ec2_app_profile.name
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = var.ec2_root_volume_size
      volume_type           = "gp3"
      iops                  = 3000
      throughput            = 125
      encrypted             = true
      delete_on_termination = true
    }
  }

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${var.project_name}-backend-node"
    }
  }

  tag_specifications {
    resource_type = "volume"
    tags = {
      Name = "${var.project_name}-backend-node"
    }
  }

  user_data = base64encode(<<-EOF
    #!/bin/bash
    set -euo pipefail

    dnf install -y nodejs20 mariadb105 tar gzip

    mkdir -p /opt/${var.project_name}-backend /etc/ssl/rds
    aws s3 cp "s3://${aws_s3_bucket.artifacts.id}/releases/backend.tar.gz" /tmp/backend.tar.gz --region "${var.aws_region}"
    tar -xzf /tmp/backend.tar.gz -C /opt/${var.project_name}-backend
    rm -f /tmp/backend.tar.gz

    curl -fsSL "https://truststore.pki.rds.amazonaws.com/${var.aws_region}/${var.aws_region}-bundle.pem" -o "/etc/ssl/rds/${var.aws_region}-bundle.pem"
    chmod 644 "/etc/ssl/rds/${var.aws_region}-bundle.pem"

    DB_PASSWORD=$(aws ssm get-parameter \
      --region "${var.aws_region}" \
      --name "${aws_ssm_parameter.db_password.name}" \
      --with-decryption \
      --query "Parameter.Value" \
      --output text)

    install -m 600 /dev/null /etc/${var.project_name}-backend.env
    printf '%s\n' \
      "PORT=8000" \
      "DB_HOST=${var.create_rds ? aws_db_instance.rds[0].address : ""}" \
      "DB_PORT=3306" \
      "DB_USER=${var.db_username}" \
      "DB_PASSWORD=$DB_PASSWORD" \
      "DB_NAME=${var.db_name}" \
      "DB_SSL_CA=/etc/ssl/rds/${var.aws_region}-bundle.pem" \
      "CORS_ORIGINS=${var.cors_origins}" \
      "S3_MEDIA_BUCKET=${var.create_phase3_prereqs || var.create_s3_cloudfront ? aws_s3_bucket.media[0].id : ""}" \
      "AWS_REGION=${var.aws_region}" \
      "CW_NAMESPACE=${var.cw_namespace}" \
      "CW_ENV=${var.cw_environment}" \
      > /etc/${var.project_name}-backend.env

    cat <<'UNIT' > /etc/systemd/system/${var.project_name}-backend.service
    [Unit]
    Description=${var.project_name} Backend API
    After=network-online.target
    Wants=network-online.target

    [Service]
    Type=simple
    WorkingDirectory=/opt/${var.project_name}-backend
    EnvironmentFile=/etc/${var.project_name}-backend.env
    ExecStart=/usr/bin/node-20 /opt/${var.project_name}-backend/index.js
    Restart=always
    RestartSec=5

    [Install]
    WantedBy=multi-user.target
    UNIT

    systemctl daemon-reload
    systemctl enable --now ${var.project_name}-backend.service
  EOF
  )

  tags = {
    Name = "${var.project_name}-backend-lt"
  }
}

resource "aws_autoscaling_group" "backend" {
  count = var.create_alb_asg ? 1 : 0

  name                      = "${var.project_name}-asg"
  min_size                  = 2
  desired_capacity          = 2
  max_size                  = 4
  vpc_zone_identifier       = [aws_subnet.private_app_az1.id, aws_subnet.private_app_az2.id]
  target_group_arns         = [aws_lb_target_group.app_tg[0].arn]
  health_check_type         = "ELB"
  health_check_grace_period = 300

  launch_template {
    id      = aws_launch_template.backend[0].id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "${var.project_name}-backend-node"
    propagate_at_launch = true
  }

  depends_on = [
    aws_iam_role_policy_attachment.ssm_core,
    aws_iam_role_policy_attachment.ec2_app_policy,
    aws_vpc_endpoint.s3_endpoint,
    aws_route.private_app_az1_nat,
    aws_route.private_app_az2_nat,
  ]
}

resource "aws_autoscaling_policy" "cpu_target_tracking" {
  count = var.create_alb_asg ? 1 : 0

  name                      = "${var.project_name}-asg-cpu-policy"
  autoscaling_group_name    = aws_autoscaling_group.backend[0].name
  policy_type               = "TargetTrackingScaling"
  estimated_instance_warmup = 300

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = 60
  }
}
