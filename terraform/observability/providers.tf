provider "aws" {
  region = var.aws_region
}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

data "aws_ami" "amazon_linux" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

data "aws_ssm_parameter" "telegram_bot_token" {
  name            = var.telegram_token_parameter
  with_decryption = true
}

data "archive_file" "telegram_lambda" {
  type        = "zip"
  source_file = "${path.module}/lambda/telegram.py"
  output_path = "${path.module}/telegram-lambda.zip"
}
