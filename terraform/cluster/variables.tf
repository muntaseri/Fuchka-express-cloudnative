variable "kubeconfig_path" {
  description = "Dedicated kubeconfig path written by the kind provider."
  type        = string
  default     = "~/.kube/fuchka-cloudnative.config"
}

variable "node_image" {
  description = "Kubernetes node image used by kind."
  type        = string
  default     = "kindest/node:v1.32.0"
}
