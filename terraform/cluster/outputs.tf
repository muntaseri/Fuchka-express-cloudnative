output "cluster_name" {
  description = "Created kind cluster."
  value       = kind_cluster.local.name
}

output "kubeconfig_path" {
  description = "Kubeconfig path to pass to the Kubernetes Terraform root."
  value       = kind_cluster.local.kubeconfig_path
}

output "context_name" {
  description = "kubectl context for the local kind cluster."
  value       = kind_cluster.local.context_name
}
