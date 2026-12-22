variable "aws_region" {
  description = "AWS region for the EKS cluster and Terraform state."
  type        = string
  default     = "us-east-1"
}

variable "cluster_name" {
  description = "Name of the managed EKS cluster."
  type        = string
  default     = "fuchka-cloudnative-eks"
}

variable "kubernetes_version" {
  description = "EKS Kubernetes minor version."
  type        = string
  default     = "1.37"
}

variable "vpc_cidr" {
  description = "CIDR block for the Terraform-managed EKS VPC; must be a /16."
  type        = string
  default     = "10.20.0.0/16"

  validation {
    condition     = try(tonumber(split("/", var.vpc_cidr)[1]), 32) == 16 && can(cidrsubnet(var.vpc_cidr, 8, 1))
    error_message = "vpc_cidr must be a valid /16 IPv4 CIDR block."
  }
}

variable "node_instance_type" {
  description = "EC2 instance type for each EKS managed worker node."
  type        = string
  default     = "t3.small"
}

variable "endpoint_public_access_cidrs" {
  description = "CIDR blocks allowed to reach the public EKS API endpoint."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}
