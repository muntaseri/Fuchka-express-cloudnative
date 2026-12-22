terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.59"
    }
  }

  backend "s3" {
    key          = "module14/fuchka-express-cloudnative/eks.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
