output "cluster_name" {
  description = "Name of the managed EKS cluster."
  value       = module.eks.cluster_name
}

output "vpc_id" {
  description = "ID of the Terraform-managed EKS VPC."
  value       = aws_vpc.eks.id
}

output "public_subnet_ids" {
  description = "IDs of the public subnets used by the EKS cluster."
  value       = aws_subnet.public[*].id
}

output "availability_zones" {
  description = "Availability Zones hosting the EKS public subnets."
  value       = aws_subnet.public[*].availability_zone
}

output "cluster_endpoint" {
  description = "EKS Kubernetes API endpoint."
  value       = module.eks.cluster_endpoint
}

output "node_group_name" {
  description = "Name of the EKS managed node group."
  value       = split(":", module.eks.eks_managed_node_groups["main"].node_group_id)[1]
}
