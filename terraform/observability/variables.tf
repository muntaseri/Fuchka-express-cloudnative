variable "aws_region" {
  description = "AWS region for the CloudWatch resources."
  type        = string
  default     = "us-east-1"
}

variable "owner" {
  description = "GitHub username applied to Owner and DevOps Guru scope tags."
  type        = string
  default     = "muntaseri"
}

variable "instance_type" {
  description = "Small EC2 type; verify current free-tier eligibility in the selected region."
  type        = string
  default     = "t3.micro"
}

variable "admin_cidr" {
  description = "Optional single Jenkins/operator CIDR allowed to SSH to the deployment host. Null disables SSH."
  type        = string
  default     = null

  validation {
    condition     = var.admin_cidr == null ? true : can(cidrhost(var.admin_cidr, 0))
    error_message = "admin_cidr must be a valid CIDR or null."
  }
}

variable "notification_email" {
  description = "Email endpoint for CloudWatch alarm notifications."
  type        = string
}

variable "telegram_token_parameter" {
  description = "SSM SecureString name containing the Telegram bot token."
  type        = string
  default     = "/fuchka/muntaseri/telegram-bot-token"
}

variable "telegram_chat_id" {
  description = "Telegram chat ID receiving alarm messages."
  type        = string
}

variable "health_check_fqdn" {
  description = "Optional public hostname for a Route 53 HTTPS health check; empty disables it."
  type        = string
  default     = ""
}

variable "enable_devops_guru" {
  description = "Set true for a tag-scoped DevOps Guru lab; set false and apply after evidence capture."
  type        = bool
  default     = false
}

variable "pipeline_job_name" {
  description = "Jenkins multibranch main job name used for the failure-streak alarm."
  type        = string
  default     = "fuchka-express/main"
}
