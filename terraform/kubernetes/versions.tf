terraform {
  required_version = ">= 1.10.0"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.17"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.30"
    }
  }

  backend "s3" {
    key          = "module14/fuchka-express-cloudnative/kubernetes.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
