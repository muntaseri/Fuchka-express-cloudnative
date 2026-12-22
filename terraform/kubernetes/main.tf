resource "kubernetes_namespace_v1" "app" {
  metadata {
    name = var.namespace
    labels = {
      owner = var.owner
      app   = "fuchka-express"
    }
  }
}

resource "kubernetes_config_map_v1" "app" {
  metadata {
    name      = "fuchka-config"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
  }

  data = {
    APP_NAME   = "fuchka-express"
    PGHOST     = "database"
    PGDATABASE = "fuchka"
    PGUSER     = "fuchka"
  }
}

resource "kubernetes_secret_v1" "database" {
  metadata {
    name      = "fuchka-database"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
  }

  type = "Opaque"
  data = {
    password = var.db_password
  }
}

resource "kubernetes_storage_class_v1" "ebs" {
  metadata {
    name = var.storage_class
  }

  storage_provisioner    = "ebs.csi.aws.com"
  reclaim_policy         = "Retain"
  volume_binding_mode    = "WaitForFirstConsumer"
  allow_volume_expansion = true

  parameters = {
    type      = "gp3"
    encrypted = "true"
  }
}

resource "kubernetes_service_v1" "database" {
  metadata {
    name      = "database"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
  }

  spec {
    selector = {
      app = "database"
    }
    port {
      name        = "postgres"
      port        = 5432
      target_port = 5432
    }
    cluster_ip = "None"
  }
}

resource "kubernetes_stateful_set_v1" "database" {
  depends_on = [kubernetes_storage_class_v1.ebs]

  metadata {
    name      = "database"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
    labels = {
      owner = var.owner
    }
  }

  spec {
    service_name = kubernetes_service_v1.database.metadata[0].name
    replicas     = 1
    selector {
      match_labels = {
        app = "database"
      }
    }
    template {
      metadata {
        labels = {
          app = "database"
        }
      }
      spec {
        container {
          name  = "postgres"
          image = "postgres:16-alpine"
          port {
            container_port = 5432
          }
          env {
            name  = "POSTGRES_DB"
            value = "fuchka"
          }
          env {
            name  = "POSTGRES_USER"
            value = "fuchka"
          }
          env {
            name = "POSTGRES_PASSWORD"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.database.metadata[0].name
                key  = "password"
              }
            }
          }
          resources {
            requests = {
              cpu    = "100m"
              memory = "128Mi"
            }
            limits = {
              cpu    = "500m"
              memory = "512Mi"
            }
          }
          volume_mount {
            name       = "data"
            mount_path = "/var/lib/postgresql/data"
            sub_path   = "postgres"
          }
        }
      }
    }
    volume_claim_template {
      metadata {
        name = "data"
      }
      spec {
        access_modes       = ["ReadWriteOnce"]
        storage_class_name = var.storage_class
        resources {
          requests = {
            storage = "2Gi"
          }
        }
      }
    }
  }
}

resource "kubernetes_deployment_v1" "backend" {
  metadata {
    name      = "backend"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
    labels = {
      app   = "backend"
      owner = var.owner
    }
  }

  spec {
    replicas = 2
    selector {
      match_labels = {
        app = "backend"
      }
    }
    template {
      metadata {
        labels = {
          app = "backend"
        }
      }
      spec {
        container {
          name              = "backend"
          image             = "${var.registry}/${var.dockerhub_namespace}/fuchka-express-backend:${var.image_tag}"
          image_pull_policy = "IfNotPresent"
          port {
            container_port = 3000
          }
          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.app.metadata[0].name
            }
          }
          env {
            name = "PGPASSWORD"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.database.metadata[0].name
                key  = "password"
              }
            }
          }
          liveness_probe {
            http_get {
              path = "/health"
              port = 3000
            }
            initial_delay_seconds = 20
            period_seconds        = 10
            timeout_seconds       = 3
            failure_threshold     = 3
          }
          readiness_probe {
            http_get {
              path = "/health"
              port = 3000
            }
            initial_delay_seconds = 5
            period_seconds        = 5
            timeout_seconds       = 3
            failure_threshold     = 3
          }
          resources {
            requests = {
              cpu    = "100m"
              memory = "128Mi"
            }
            limits = {
              cpu    = "500m"
              memory = "512Mi"
            }
          }
        }
      }
    }
  }
}

resource "kubernetes_service_v1" "backend" {
  metadata {
    name      = "backend"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
  }
  spec {
    selector = {
      app = "backend"
    }
    port {
      name        = "http"
      port        = 3000
      target_port = 3000
    }
    type = "ClusterIP"
  }
}

resource "kubernetes_deployment_v1" "frontend" {
  metadata {
    name      = "frontend"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
    labels = {
      app   = "frontend"
      owner = var.owner
    }
  }
  spec {
    replicas = 2
    selector {
      match_labels = {
        app = "frontend"
      }
    }
    template {
      metadata {
        labels = {
          app = "frontend"
        }
      }
      spec {
        container {
          name              = "frontend"
          image             = "${var.registry}/${var.dockerhub_namespace}/fuchka-express-frontend:${var.image_tag}"
          image_pull_policy = "IfNotPresent"
          port {
            container_port = 80
          }
          resources {
            requests = {
              cpu    = "50m"
              memory = "64Mi"
            }
            limits = {
              cpu    = "250m"
              memory = "256Mi"
            }
          }
        }
      }
    }
  }
}

resource "kubernetes_service_v1" "frontend" {
  metadata {
    name      = "frontend"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
  }
  spec {
    selector = {
      app = "frontend"
    }
    port {
      name        = "http"
      port        = 80
      target_port = 80
      node_port   = 30080
    }
    type = "NodePort"
  }
}

resource "kubernetes_horizontal_pod_autoscaler_v2" "backend" {
  metadata {
    name      = "backend"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
  }
  spec {
    min_replicas = 2
    max_replicas = 5
    scale_target_ref {
      api_version = "apps/v1"
      kind        = "Deployment"
      name        = kubernetes_deployment_v1.backend.metadata[0].name
    }
    metric {
      type = "Resource"
      resource {
        name = "cpu"
        target {
          type                = "Utilization"
          average_utilization = 70
        }
      }
    }
  }
  depends_on = [helm_release.metrics_server]
}

resource "kubernetes_namespace_v1" "monitoring" {
  metadata {
    name = "fuchka-monitoring"
    labels = {
      owner = var.owner
    }
  }
}

resource "helm_release" "metrics_server" {
  name             = "metrics-server"
  repository       = "https://kubernetes-sigs.github.io/metrics-server/"
  chart            = "metrics-server"
  namespace        = kubernetes_namespace_v1.monitoring.metadata[0].name
  create_namespace = false
  values = [yamlencode({
    args = ["--kubelet-insecure-tls"]
  })]
}

resource "helm_release" "kube_prometheus_stack" {
  name             = "kube-prometheus-stack"
  repository       = "https://prometheus-community.github.io/helm-charts"
  chart            = "kube-prometheus-stack"
  namespace        = kubernetes_namespace_v1.monitoring.metadata[0].name
  create_namespace = false
  timeout          = 900
  values = [yamlencode({
    grafana = {
      sidecar = {
        dashboards = {
          enabled         = true
          label           = "grafana_dashboard"
          searchNamespace = kubernetes_namespace_v1.monitoring.metadata[0].name
        }
      }
    }
    alertmanager = {
      config = {
        global = {
          smtp_smarthost     = var.smtp_smarthost
          smtp_from          = var.smtp_from
          smtp_auth_username = var.smtp_username
          smtp_auth_password = var.smtp_password
          smtp_auth_identity = var.smtp_username
          smtp_require_tls   = true
        }
        route = {
          receiver = "email"
        }
        receivers = [{
          name = "email"
          email_configs = [{
            to            = var.notification_email
            send_resolved = true
          }]
        }]
      }
    }
    additionalPrometheusRulesMap = {
      "fuchka-restart-alerts" = {
        groups = [{
          name = "fuchka-pod-health"
          rules = [{
            alert = "FuchkaBackendRestarting"
            expr  = "increase(kube_pod_container_status_restarts_total{namespace=\"${var.namespace}\",pod=~\"backend.*\"}[10m]) > 3"
            for   = "2m"
            labels = {
              severity = "warning"
            }
            annotations = {
              summary = "A Fuchka backend pod restarted more than three times in ten minutes."
            }
          }]
        }]
      }
    }
  })]
}

resource "kubernetes_config_map_v1" "kitchen_floor_dashboard" {
  metadata {
    name      = "kitchen-floor-dashboard"
    namespace = kubernetes_namespace_v1.monitoring.metadata[0].name
    labels = {
      grafana_dashboard = "1"
    }
  }
  data = {
    "kitchen-floor.json" = file("${path.module}/kitchen-floor.json")
  }
  depends_on = [helm_release.kube_prometheus_stack]
}
