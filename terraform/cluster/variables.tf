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

variable "vpc_id" {
  description = "Existing VPC for the EKS cluster."
  type        = string
  default     = "vpc-0f812eeeae90de7e2"
}

variable "subnet_ids" {
  description = "At least two public subnet IDs in different Availability Zones."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "Provide at least two public subnet IDs in different Availability Zones."
  }
}

variable "node_instance_type" {
  description = "EC2 instance type for each EKS managed worker node."
  type        = string
  default     = "t3.medium"
}

variable "endpoint_public_access_cidrs" {
  description = "CIDR blocks allowed to reach the public EKS API endpoint."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}
