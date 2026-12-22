output "namespace" {
  description = "Application namespace."
  value       = kubernetes_namespace_v1.app.metadata[0].name
}

output "frontend_node_port" {
  description = "Frontend NodePort; use kubectl port-forward through the authenticated EKS kubeconfig."
  value       = kubernetes_service_v1.frontend.spec[0].port[0].node_port
}
