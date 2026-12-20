resource "aws_cloudwatch_log_group" "backend" {
  name              = "/fuchka/${var.owner}/backend"
  retention_in_days = 7
}

resource "aws_iam_role" "ec2_cloudwatch" {
  name = "fuchka-${var.owner}-cloudwatch-agent"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "ec2.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "cloudwatch_agent" {
  role       = aws_iam_role.ec2_cloudwatch.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_instance_profile" "cloudwatch_agent" {
  name = "fuchka-${var.owner}-cloudwatch-agent"
  role = aws_iam_role.ec2_cloudwatch.name
}

resource "aws_security_group" "watchman" {
  name        = "fuchka-${var.owner}-watchman"
  description = "CloudWatch agent host; no inbound ports."
  vpc_id      = data.aws_vpc.default.id

  dynamic "ingress" {
    for_each = var.admin_cidr == null ? [] : [var.admin_cidr]
    content {
      description = "Optional Jenkins/operator SSH access from one trusted CIDR."
      from_port   = 22
      to_port     = 22
      protocol    = "tcp"
      cidr_blocks = [ingress.value]
    }
  }

  egress {
    description = "CloudWatch and package repository egress."
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name  = "fuchka-${var.owner}-watchman"
    Owner = var.owner
  }
}

resource "aws_instance" "watchman" {
  ami                         = data.aws_ami.amazon_linux.id
  instance_type               = var.instance_type
  subnet_id                   = data.aws_subnets.default.ids[0]
  vpc_security_group_ids      = [aws_security_group.watchman.id]
  iam_instance_profile        = aws_iam_instance_profile.cloudwatch_agent.name
  associate_public_ip_address = true
  user_data                   = templatefile("${path.module}/cloudwatch-agent.sh.tftpl", { owner = var.owner })
  user_data_replace_on_change = true

  metadata_options {
    http_tokens = "required"
  }

  root_block_device {
    encrypted             = true
    volume_size           = 8
    volume_type           = "gp3"
    delete_on_termination = true
  }

  tags = {
    Name                = "fuchka-${var.owner}-watchman"
    Owner               = var.owner
    "DevOps-Guru-Owner" = var.owner
  }
}

resource "aws_cloudwatch_log_metric_filter" "errors" {
  name           = "FuchkaErrors"
  log_group_name = aws_cloudwatch_log_group.backend.name
  pattern        = "ERROR"

  metric_transformation {
    name      = "FuchkaErrors"
    namespace = "Fuchka/${var.owner}"
    value     = "1"
    unit      = "Count"
  }
}

resource "aws_sns_topic" "alarms" {
  name = "fuchka-${var.owner}-alarms"
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.notification_email
}

resource "aws_iam_role" "telegram_lambda" {
  name = "fuchka-${var.owner}-telegram-notifier"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "lambda.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_logs" {
  role       = aws_iam_role.telegram_lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "telegram_ssm" {
  name = "read-telegram-token"
  role = aws_iam_role.telegram_lambda.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ssm:GetParameter"]
      Resource = data.aws_ssm_parameter.telegram_bot_token.arn
    }]
  })
}

resource "aws_lambda_function" "telegram" {
  function_name    = "fuchka-${var.owner}-telegram-notifier"
  role             = aws_iam_role.telegram_lambda.arn
  runtime          = "python3.12"
  handler          = "telegram.handler"
  filename         = data.archive_file.telegram_lambda.output_path
  source_code_hash = data.archive_file.telegram_lambda.output_base64sha256
  timeout          = 15
  memory_size      = 128

  environment {
    variables = {
      TELEGRAM_TOKEN_PARAMETER = var.telegram_token_parameter
      TELEGRAM_CHAT_ID         = var.telegram_chat_id
    }
  }
}

resource "aws_lambda_permission" "from_sns" {
  statement_id  = "AllowExecutionFromSNS"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.telegram.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.alarms.arn
}

resource "aws_sns_topic_subscription" "telegram" {
  topic_arn  = aws_sns_topic.alarms.arn
  protocol   = "lambda"
  endpoint   = aws_lambda_function.telegram.arn
  depends_on = [aws_lambda_permission.from_sns]
}

resource "aws_cloudwatch_metric_alarm" "cpu" {
  alarm_name          = "Fuchka-${var.owner}-CPU-High"
  alarm_description   = "EC2 CPU exceeded 80% for five minutes."
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 5
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  dimensions = {
    InstanceId = aws_instance.watchman.id
  }
  alarm_actions = [aws_sns_topic.alarms.arn]
  ok_actions    = [aws_sns_topic.alarms.arn]
}

resource "aws_cloudwatch_metric_alarm" "disk" {
  alarm_name          = "Fuchka-${var.owner}-Disk-High"
  alarm_description   = "CloudWatch Agent disk use exceeded 85%."
  namespace           = "CWAgent"
  metric_name         = "disk_used_percent"
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  threshold           = 85
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  dimensions = {
    InstanceId = aws_instance.watchman.id
  }
  alarm_actions = [aws_sns_topic.alarms.arn]
  ok_actions    = [aws_sns_topic.alarms.arn]
}

resource "aws_cloudwatch_metric_alarm" "errors" {
  alarm_name          = "Fuchka-${var.owner}-Errors"
  alarm_description   = "More than five backend ERROR lines in one minute."
  namespace           = "Fuchka/${var.owner}"
  metric_name         = aws_cloudwatch_log_metric_filter.errors.metric_transformation[0].name
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  datapoints_to_alarm = 1
  threshold           = 5
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alarms.arn]
  ok_actions          = [aws_sns_topic.alarms.arn]
}

resource "aws_cloudwatch_composite_alarm" "shop_on_fire" {
  alarm_name        = "Shop on Fire 🔥"
  alarm_description = "Fires only when both CPU and backend errors are in ALARM."
  alarm_rule        = "ALARM(\"${aws_cloudwatch_metric_alarm.cpu.alarm_name}\") AND ALARM(\"${aws_cloudwatch_metric_alarm.errors.alarm_name}\")"
  alarm_actions     = [aws_sns_topic.alarms.arn]
  ok_actions        = [aws_sns_topic.alarms.arn]
}

resource "aws_cloudwatch_metric_alarm" "cpu_anomaly" {
  alarm_name          = "Fuchka-${var.owner}-CPU-Anomaly"
  alarm_description   = "CPU moved outside a two-standard-deviation anomaly band."
  comparison_operator = "LessThanLowerOrGreaterThanUpperThreshold"
  evaluation_periods  = 5
  datapoints_to_alarm = 3
  threshold_metric_id = "band"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alarms.arn]
  ok_actions          = [aws_sns_topic.alarms.arn]

  metric_query {
    id          = "band"
    expression  = "ANOMALY_DETECTION_BAND(cpu, 2)"
    label       = "CPU anomaly band"
    return_data = false
  }

  metric_query {
    id          = "cpu"
    return_data = true
    metric {
      namespace   = "AWS/EC2"
      metric_name = "CPUUtilization"
      period      = 60
      stat        = "Average"
      dimensions = {
        InstanceId = aws_instance.watchman.id
      }
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "pipeline_failures" {
  alarm_name          = "Fuchka-${var.owner}-Three-Main-Failures"
  alarm_description   = "Three failed main-branch builds in a row."
  namespace           = "Fuchka/CICD"
  metric_name         = "PipelineFailureStreak"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 1
  datapoints_to_alarm = 1
  threshold           = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions = {
    Job    = var.pipeline_job_name
    Branch = "main"
  }
  alarm_actions = [aws_sns_topic.alarms.arn]
  ok_actions    = [aws_sns_topic.alarms.arn]
}

resource "aws_route53_health_check" "shop" {
  count             = var.health_check_fqdn == "" ? 0 : 1
  fqdn              = var.health_check_fqdn
  port              = 443
  type              = "HTTPS"
  resource_path     = "/health"
  failure_threshold = 3
  request_interval  = 30
  measure_latency   = true
  enable_sni        = true
  tags = {
    Name  = "Fuchka-${var.owner}-health"
    Owner = var.owner
  }
}

resource "aws_cloudwatch_metric_alarm" "health_check" {
  count               = var.health_check_fqdn == "" ? 0 : 1
  alarm_name          = "Fuchka-${var.owner}-Health-Check"
  alarm_description   = "Route 53 HTTPS health check is failing."
  namespace           = "AWS/Route53"
  metric_name         = "HealthCheckStatus"
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  dimensions = {
    HealthCheckId = aws_route53_health_check.shop[0].id
  }
  alarm_actions = [aws_sns_topic.alarms.arn]
  ok_actions    = [aws_sns_topic.alarms.arn]
}

resource "aws_cloudwatch_dashboard" "ops" {
  dashboard_name = "Fuchka-Ops-${var.owner}"
  dashboard_body = jsonencode([
    {
      type   = "metric"
      x      = 0
      y      = 0
      width  = 12
      height = 6
      properties = {
        title  = "EC2 CPU"
        region = var.aws_region
        metrics = [
          ["AWS/EC2", "CPUUtilization", "InstanceId", aws_instance.watchman.id]
        ]
        period = 60
        stat   = "Average"
      }
    },
    {
      type   = "metric"
      x      = 12
      y      = 0
      width  = 12
      height = 6
      properties = {
        title  = "Memory and disk used (%)"
        region = var.aws_region
        metrics = [
          ["CWAgent", "mem_used_percent", "InstanceId", aws_instance.watchman.id],
          [".", "disk_used_percent", ".", "."]
        ]
        period = 60
        stat   = "Average"
      }
    },
    {
      type   = "metric"
      x      = 0
      y      = 6
      width  = 12
      height = 6
      properties = {
        title  = "Fuchka errors"
        region = var.aws_region
        metrics = [
          ["Fuchka/${var.owner}", "FuchkaErrors"]
        ]
        period = 60
        stat   = "Sum"
      }
    },
    {
      type   = "log"
      x      = 12
      y      = 6
      width  = 12
      height = 6
      properties = {
        title         = "Last 20 backend errors"
        region        = var.aws_region
        view          = "table"
        logGroupNames = [aws_cloudwatch_log_group.backend.name]
        query         = "fields @timestamp, @message | filter @message like /ERROR/ | sort @timestamp desc | limit 20"
        queryLanguage = "CWLI"
        stacked       = false
        period        = 60
      }
    }
  ])
}

resource "aws_devopsguru_resource_collection" "owner_scope" {
  count = var.enable_devops_guru ? 1 : 0
  type  = "AWS_TAGS"

  tags {
    app_boundary_key = "DevOps-Guru-Owner"
    tag_values       = [var.owner]
  }
}
