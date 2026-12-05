# AMI mais recente do Amazon Linux 2023, resolvida em tempo de execução
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

# Role que permite o acesso via Session Manager
resource "aws_iam_role" "runner" {
  name = "${var.project_name}-${var.environment}-runner-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = {
    Name        = "${var.project_name}-${var.environment}-runner-role"
    Environment = var.environment
  }
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.runner.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "runner" {
  name = "${var.project_name}-${var.environment}-runner-profile"
  role = aws_iam_role.runner.name
}

# Security group: sem entrada, apenas saída
resource "aws_security_group" "runner" {
  name        = "${var.project_name}-${var.environment}-runner-sg"
  description = "Instancia de execucao do experimento"
  vpc_id      = var.vpc_id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name        = "${var.project_name}-${var.environment}-runner-sg"
    Environment = var.environment
  }
}

resource "aws_instance" "runner" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.instance_type
  subnet_id              = var.private_subnet_id
  vpc_security_group_ids = [aws_security_group.runner.id]
  iam_instance_profile   = aws_iam_instance_profile.runner.name

  associate_public_ip_address = false

  user_data = <<-EOF
    #!/bin/bash
    dnf install -y python3-pip postgresql15
    pip3 install psycopg2-binary
  EOF

  tags = {
    Name        = "${var.project_name}-${var.environment}-runner"
    Environment = var.environment
    Role        = "experiment-runner"
  }
}