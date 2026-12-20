terraform {
  required_version = ">= 1.10.0"

  required_providers {
    kind = {
      source  = "tehcyx/kind"
      version = "~> 0.13"
    }
  }

  backend "s3" {
    key          = "module14/fuchka-express-cloudnative/kind.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
