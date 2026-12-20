provider "aws" {
  region = var.aws_region
}

provider "kubernetes" {
  config_path = pathexpand(var.kubeconfig_path)
}

provider "helm" {
  kubernetes {
    config_path = pathexpand(var.kubeconfig_path)
  }
}

data "aws_ssm_parameter" "telegram_bot_token" {
  name            = var.telegram_token_parameter
  with_decryption = true
}
