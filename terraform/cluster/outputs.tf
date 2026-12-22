output "cluster_name" {
  description = "Name of the managed EKS cluster."
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "EKS Kubernetes API endpoint."
  value       = module.eks.cluster_endpoint
}

output "node_group_name" {
  description = "Name of the EKS managed node group."
  value       = module.eks.eks_managed_node_groups["main"].node_group_name
}
