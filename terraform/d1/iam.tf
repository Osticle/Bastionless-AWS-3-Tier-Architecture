resource "aws_iam_role" "ec2_ssm_role" {
  count = var.create_iam_ssm ? 1 : 0

  name = "${var.project_name}-ec2-ssm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })

  tags = {
    Name = "${var.project_name}-ec2-ssm-role"
  }
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  count = var.create_iam_ssm ? 1 : 0

  role       = aws_iam_role.ec2_ssm_role[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2_ssm_profile" {
  count = var.create_iam_ssm ? 1 : 0

  name = "${var.project_name}-ec2-ssm-profile"
  role = aws_iam_role.ec2_ssm_role[0].name

  tags = {
    Name = "${var.project_name}-ec2-ssm-profile"
  }
}
