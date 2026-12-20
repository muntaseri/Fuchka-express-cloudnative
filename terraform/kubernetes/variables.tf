variable "aws_region" {
  description = "AWS region for SSM and Terraform state."
  type        = string
  default     = "us-east-1"
}

variable "kubeconfig_path" {
  description = "Path to a kubeconfig for the local kind cluster."
  type        = string
  default     = "~/.kube/config"
}

variable "namespace" {
  description = "Application namespace."
  type        = string
  default     = "fuchka-muntaseri"

  validation {
    condition     = can(regex("^fuchka-[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.namespace))
    error_message = "namespace must use the fuchka-<github-username> format."
  }
}

variable "owner" {
  description = "GitHub username applied as the Owner label."
  type        = string
  default     = "muntaseri"
}

variable "registry" {
  description = "Container registry hostname."
  type        = string
  default     = "docker.io"
}

variable "dockerhub_namespace" {
  description = "Docker Hub namespace containing the application images."
  type        = string
  default     = "muntaseri"
}

variable "image_tag" {
  description = "Immutable application image tag, normally the short Git SHA."
  type        = string
  default     = "latest"
}

variable "db_password" {
  description = "Database password passed from Jenkins Credentials as TF_VAR_db_password."
  type        = string
  sensitive   = true
}

variable "storage_class" {
  description = "Storage class used by the PostgreSQL PVC."
  type        = string
  default     = "standard"
}

variable "telegram_token_parameter" {
  description = "SSM SecureString containing the Telegram bot token."
  type        = string
  default     = "/fuchka/muntaseri/telegram-bot-token"
}

variable "telegram_chat_id" {
  description = "Telegram chat ID used by Alertmanager."
  type        = string
}
