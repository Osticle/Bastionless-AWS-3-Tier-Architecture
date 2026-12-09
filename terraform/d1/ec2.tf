resource "aws_instance" "webserver_az1" {
  count = var.create_vpc && var.create_private_app_subnets && var.create_ec2_sg && var.create_iam_ssm && var.create_ec2 ? 1 : 0

  ami                         = var.ec2_ami_id
  instance_type               = var.ec2_instance_type
  subnet_id                   = aws_subnet.private_app_az1[0].id
  vpc_security_group_ids      = [aws_security_group.ec2_sg[0].id]
  iam_instance_profile        = aws_iam_instance_profile.ec2_ssm_profile[0].name
  associate_public_ip_address = false
  key_name                    = null

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 8
    delete_on_termination = true
  }

  tags = {
    Name = "${var.project_name}-webserver-az1"
  }
}
