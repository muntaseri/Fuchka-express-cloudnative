# Fuchka Express Goes Cloud-Native

Module 14 lab: Jenkins CI/CD, a Terraform-managed local Kubernetes cluster, CloudWatch, Prometheus/Grafana, SNS/Telegram notifications, and scoped DevOps Guru coverage.

> **Important:** This repository contains deployable configuration and runbooks. No AWS infrastructure, Kubernetes workload, alarm, canary, or DevOps Guru coverage has been applied from this workspace. The evidence and measured DORA values below will be added after running the lab in real environment.

## Architecture

```mermaid
flowchart LR
  Dev[Git push / PR] --> J[Jenkins]
  J -->|Test, build| DH[Docker Hub]
  J -->|main + docker-compose| EC2[Terraform-managed EC2]
  J -->|main + kubernetes| TF[Terraform]
  TF --> K[Amazon EKS cluster]
  K --> DB[(PostgreSQL StatefulSet + PVC)]
  K --> Prom[Prometheus + Grafana]
  EC2 --> CW[CloudWatch Agent]
  CW --> Logs[CloudWatch Logs]
  CW --> Metrics[CloudWatch metrics / alarms / dashboard]
  Logs --> Alarm[Metric filter + alarms]
  Alarm --> SNS[SNS email]
  SNS --> Lambda[Telegram Lambda]
  Prom --> Alertmanager[Alertmanager]
  Alertmanager --> TG[Telegram bot]
  EC2 -. Owner-scoped tag .-> Guru[DevOps Guru]
```

The app and core Kubernetes objects live in `app/` and `terraform/kubernetes/`. `terraform/cluster/` provisions a Kubernetes 1.37 EKS control plane and three `t3.small` managed worker nodes in the configured existing VPC. The small nodes may be resource-constrained for the full monitoring and application stack; increase `node_instance_type` if pods remain pending. `terraform/observability/` builds the EC2 CloudWatch Agent host, alarms, dashboard, SNS topic, and Telegram notifier.

## Mission 1: Pipeline makeover

The Jenkinsfile is [app/Jenkinsfile](./app/Jenkinsfile). Configure the job as a **Multibranch Pipeline** so Declarative `when { branch 'main' }` works as intended.

| Before | After | Why |
|---|---|---|
| No stage timeout or build retention | 60-minute timeout, timestamps, retain 10 builds, disable concurrent builds | Allow time for EKS provisioning and improve logs |
| Image, registry, and app values repeated in commands | Centralized in `environment {}` | One source of truth |
| Push/deploy were not explicitly branch-gated | `Push` and `Deploy` run only on `main`; `Test` runs on every branch for deploy actions | Safe PR/feature-branch validation |
| One deployment path | `DEPLOY_TARGET` offers `docker-compose` or `kubernetes` (EKS) | Choose the target without editing the pipeline |
| No Compose shutdown action | `DEPLOY_ACTION=docker-compose-down` stops the remote Compose stack and skips Test/Build/Push | Stop the application without rebuilding or pushing images |
| No EKS teardown action | `DEPLOY_ACTION=eks-destroy` with `DEPLOY_TARGET=kubernetes` and `CONFIRM_EKS_DESTROY=true` removes the workload, PostgreSQL EBS volume, and EKS cluster | Tear down EKS resources deliberately; PostgreSQL data is permanently deleted, while the Terraform state bucket is preserved |
| No pipeline metrics | `post { always { ... } }` publishes duration, success, deployment count, and failure streak to CloudWatch | Observe CI/CD health |

Pipeline changes are intended to be made on a branch and merged by PR. Do not edit the Jenkins job in the UI or use Replay.

### Jenkins setup

Configure these credentials (the IDs are referenced by the pipeline):

| Credential ID | Type | Use |
|---|---|---|
| `dockerhub-creds` | username/password | Push images |
| `db-password` | secret text | Compose deployment or `TF_VAR_db_password` |
| `aws-credentials` | AWS credentials | CloudWatch metrics and Terraform AWS access |
| `terraform-state-bucket` | secret text | S3 bucket name for remote state |
| `telegram-chat-id` | secret text | Alertmanager Telegram receiver |
| `shop-ssh-key` | SSH private key | Compose deployment or shutdown on the EC2 host |

For the Compose target, define Jenkins global environment values `SHOP_HOST` (the Terraform EC2 `public_dns` output) and `SHOP_USER` (`ec2-user`). Set the EC2 `admin_cidr` Terraform variable to the Jenkins agent's fixed egress CIDR if using SSH; SSH ingress is disabled by default.

For EKS deployments, set the Jenkins global environment variable `TF_VAR_subnet_ids` to a JSON list of at least two public subnet IDs in different Availability Zones, for example `["subnet-0123456789abcdef0","subnet-0abcdef0123456789"]`. The cluster root defaults to VPC `vpc-0f812eeeae90de7e2`; override it with `TF_VAR_vpc_id` if needed. The public subnets must route to an Internet Gateway and auto-assign public IPv4 addresses so the worker nodes can join the cluster and pull images.

The EKS API endpoint is public and currently allows `0.0.0.0/0` as requested; restrict it with `TF_VAR_endpoint_public_access_cidrs` (a JSON list of trusted CIDRs, ideally the Jenkins agent's fixed egress CIDR) before using this beyond a lab. IAM authentication is still required.

The agent needs Docker, Terraform 1.10+, AWS CLI, kubectl, and AWS credentials. The AWS credential needs access to the Terraform S3 state files, CloudWatch metric publishing/logs, SSM `GetParameter`, EC2 `DescribeVolumes`, and permission to manage EKS, VPC/subnet metadata, IAM roles/policies, KMS keys, EKS add-ons, and the required `iam:PassRole` operations. The EBS CSI role also needs permission to delete the database volume during teardown. The EKS cluster grants the Terraform caller administrator access through an EKS access entry. The Jenkins AWS credential must be available to PR builds too because the `post` block publishes metrics for every result.

## Mission 2: Kubernetes kitchen

The EKS cluster and managed node group are managed by Terraform in `terraform/cluster/`; their state key is `module14/fuchka-express-cloudnative/eks.tfstate`. Workload and chart state is separate at `module14/fuchka-express-cloudnative/kubernetes.tfstate`. Both use S3 native lockfiles. The Observability root has a third key, `module14/fuchka-express-cloudnative/observability.tfstate`; none reuse the Module 13 key. The former kind state key `module14/fuchka-express-cloudnative/kind.tfstate` is not migrated or deleted by this change.

Create an encrypted, versioned S3 state bucket with public access blocked before running Terraform. Set `TF_STATE_BUCKET` and `AWS_REGION` in Jenkins. For local setup:

```sh
export TF_STATE_BUCKET='your-terraform-state-bucket'
export AWS_REGION='us-east-1'
export TF_VAR_subnet_ids='["subnet-0123456789abcdef0","subnet-0abcdef0123456789"]'

terraform -chdir=terraform/cluster init \
  -backend-config="bucket=$TF_STATE_BUCKET" \
  -backend-config="region=$AWS_REGION"
terraform -chdir=terraform/cluster apply -var="aws_region=$AWS_REGION"
aws eks update-kubeconfig \
  --region "$AWS_REGION" \
  --name "$(terraform -chdir=terraform/cluster output -raw cluster_name)"
```

Before deploying, store the Telegram bot token as an SSM `SecureString` named `/fuchka/muntaseri/telegram-bot-token`. Supply the chat ID and database password through Jenkins Credentials (or secure environment variables locally); never commit either value. Jenkins generates a temporary kubeconfig with `aws eks update-kubeconfig` using its AWS credential; no kubeconfig file credential is required. The Kubernetes root reads the bot token from SSM and creates:

- Namespace `fuchka-muntaseri`, app ConfigMap, and a DB Secret.
- Frontend/backend Deployments and Services; the frontend is NodePort 30080.
- PostgreSQL StatefulSet with an encrypted `gp3` EBS volume provisioned by the EBS CSI add-on and EKS Pod Identity.
- Backend liveness/readiness probes at `/health`.
- CPU/memory requests and limits on all application containers.
- Backend HPA: CPU 70%, 2–5 replicas.
- metrics-server, kube-prometheus-stack, the Kitchen Floor dashboard, and a restart PrometheusRule routed to Alertmanager/Telegram.

Terraform's `sensitive` marking prevents accidental CLI display, but Kubernetes Secrets and provider values are still present in Terraform state. Protect the S3 bucket, encrypt it, restrict access, and do not publish state files.

The pipeline with `DEPLOY_TARGET=kubernetes` applies `terraform/cluster` and `terraform/kubernetes` with the short Git SHA as `image_tag`, generates an EKS kubeconfig from the Jenkins AWS credential, then waits for backend and frontend rollouts. On a rollout error it runs `kubectl rollout undo` for both deployments and fails the build. To stop the Compose stack on the EC2 host, run the main-branch job with `DEPLOY_TARGET=docker-compose` and `DEPLOY_ACTION=docker-compose-down`. This runs `docker compose down` without `-v`, so the named PostgreSQL data volume is preserved; the previously deployed Compose directory and `.env` file must still exist on the host.

To destroy EKS, run the main-branch job with `DEPLOY_TARGET=kubernetes`, `DEPLOY_ACTION=eks-destroy`, and `CONFIRM_EKS_DESTROY=true`. This destructive action skips Test/Build/Push, deletes the Kubernetes workload and database PVC, changes its retained PV reclaim policy so the EBS volume is deleted, waits for that volume deletion, then destroys the Kubernetes and EKS Terraform roots. It requires the existing AWS credentials, Terraform state bucket, database-password and Telegram-chat-ID credentials, and `TF_VAR_subnet_ids`. If cleanup fails, the pipeline stops before destroying the EKS cluster. The Terraform state bucket is not deleted. PostgreSQL data cannot be recovered; take a backup first if it may be needed.

Check metrics and access the app:

```sh
kubectl top nodes
kubectl top pods -n fuchka-muntaseri
kubectl get hpa -n fuchka-muntaseri
kubectl port-forward -n fuchka-muntaseri service/frontend 8080:80
```

Open `http://127.0.0.1:8080`. The page retains Montaser's Tetul Special and shows “served from Kubernetes”.

For the scale test, install `hey`, then run:

```sh
./scripts/hpa-load-test.sh
```

The script watches the HPA, port-forwards to the backend, applies a configurable load (`LOAD_DURATION`, `CONCURRENCY`), and writes watch output to `evidence/kubectl-get-hpa-watch.txt`. Allow at least 90 seconds after the load for scale-down. Capture terminal output and Grafana panels as screenshots in `evidence/`; no run evidence is included yet.

## Mission 3: CloudWatch eyes

`terraform/observability/` creates:

- A small EC2 instance with `Owner=muntaseri`, no inbound ports by default, an IAM instance profile, and no server-side access keys.
- CloudWatch Agent installation/configuration from user data for memory %, disk %, swap %, and Docker JSON logs.
- `/fuchka/muntaseri/backend` with 7-day retention and an `ERROR` metric filter (`FuchkaErrors`).
- `Fuchka-Ops-muntaseri` with CPU, memory, disk, error-count, and last-20-error Logs Insights widgets.
- SNS email and Lambda-to-Telegram subscriptions. The Lambda reads its bot token from SSM at invocation time.

SNS email subscriptions require the recipient to confirm the subscription. Set the token in SSM before applying. Example (the token is read from the environment, not source):

```sh
aws ssm put-parameter \
  --name /fuchka/muntaseri/telegram-bot-token \
  --type SecureString \
  --value "$TELEGRAM_BOT_TOKEN" \
  --overwrite
```

Initialize the Observability root with the separate S3 backend key and provide `notification_email` and `telegram_chat_id` through secure Terraform variables. Set `admin_cidr` only if Compose-over-SSH is needed. The `health_check_fqdn` variable enables a Route 53 HTTPS health check and alarm; it defaults to empty because a real public hostname is required.

## Missions 4–5: Monitoring and alarm bells

The `kube-prometheus-stack` Helm release includes Prometheus/Grafana and a PrometheusRule for backend restarts. Grafana's provisioned **Kitchen Floor** dashboard tracks node readiness, CPU/memory by pod, restarts, and backend HPA replicas. Alertmanager sends both firing and resolved notifications to Telegram.

Terraform also defines CPU (>80% for five one-minute periods), disk (>85%), backend errors (>5 per minute), Route 53 health-check failure (when a hostname is provided), the `Shop on Fire 🔥` composite alarm (CPU **and** errors), and SNS ALARM/OK actions. The main-branch failure alarm uses a Jenkins-published `PipelineFailureStreak` metric so it can signal three consecutive failures rather than three failures in an arbitrary time bucket.

Capture `kubectl top`, `kubectl get hpa -w`, Grafana, CloudWatch alarm transitions, and SNS email/Telegram ALARM and OK messages in `evidence/` after running the lab.

## Mission 6: AI watchman

The `Fuchka-...-CPU-Anomaly` alarm uses `ANOMALY_DETECTION_BAND(cpu, 2)`. First generate ordinary application activity for several hours so CloudWatch can learn a baseline, then generate a brief high-concurrency spike with `hey` against the EC2-hosted app. Record the normal interval, spike, grey band, and alarm transition in screenshots.

A fixed CPU threshold is not workload-aware: a threshold high enough to tolerate a predictable rush can miss a smaller but unusual deviation, while a lower static threshold can alert during ordinary busy periods. The anomaly band compares current behavior with the learned pattern instead.

DevOps Guru is controlled by `enable_devops_guru` (default `false` to avoid unexpected charges). Set it to `true` for the lab and apply; the collection selects only resources tagged `DevOps-Guru-Owner=muntaseri`. The EC2 also has the required `Owner=muntaseri` tag. The AWS API requires the `DevOps-Guru-` prefix on tag-collection keys, so this dedicated tag scopes coverage to the same owner value instead of enabling account-wide analysis. Allow baseline data, run a controlled failure, capture an insight if one appears, then set the variable to `false` and apply to disable the collection. DevOps Guru may show no insight until it has enough baseline data.

## Mission 7: CI/CD monitoring and DORA

Jenkins publishes `PipelineDuration` (seconds), `PipelineSuccess` (1/0), `DeploymentCount`, and `PipelineFailureStreak` with `Job` and `Branch` dimensions. The CloudWatch alarm fires when the `main` failure streak reaches three.

No Jenkins instance/build history was available in this workspace, so the required 10-run experiment and DORA measurements have **not** been performed. Fill this table using actual build/deployment history; do not treat blanks as zero:

| DORA metric | Measured value | Measurement window/source |
|---|---:|---|
| Deployment Frequency | Pending 10-build run | Successful production deploys per day |
| Lead Time for Changes | Pending 10-build run | Commit timestamp to production deployment |
| Change Failure Rate | Pending 10-build run | Failed/rolled-back deployments ÷ deployments |
| MTTR | Pending 10-build run | Incident start to service recovery |

CI/CD monitoring practices configured in this repository (verify runtime behavior with the listed evidence):

1. Immutable short-SHA image tags are used by Terraform deployments (`IMAGE_TAG`).
2. Tests run on every branch; only `main` pushes images and deploys (`when { branch 'main' }`).
3. Pipeline execution is time-bounded, timestamped, serialized, and retains the latest ten builds.
4. Docker, DB, AWS, and Telegram configuration is supplied through Jenkins credentials/SSM rather than committed secrets; Jenkins creates kubeconfig temporarily with AWS CLI.
5. Pipeline duration, result, deployment count, and failure streak are emitted to CloudWatch with job/branch dimensions.
6. Backend rollout failures trigger automatic `kubectl rollout undo`.
7. Terraform state uses encrypted S3 storage, separate keys, and native state locking.

## Mission 8: Final report

### Monitoring comparison

| Tool | Best fit in this setup | Trade-off observed/design choice |
|---|---|---|
| Zabbix | Existing host availability and traditional server checks | Useful for the existing infrastructure watch; less integrated with AWS-native alarm workflows |
| CloudWatch | EC2/agent metrics, logs, alarms, dashboards, SNS, and AWS resource signals | AWS-native and low setup friction here; billing/metric dimensions and retention need active control |
| Prometheus | Kubernetes pod/HPA metrics and PromQL-based alert rules | Kubernetes-native flexibility; requires Prometheus/Grafana capacity and retention management |

### Evidence still to capture

| Evidence | Suggested file |
|---|---|
| `kubectl top nodes` and pods | `evidence/kubectl-top.png` |
| HPA scale-up/down and `kubectl get hpa -w` | `evidence/hpa-scale.png`, `evidence/kubectl-get-hpa-watch.txt` |
| Kitchen Floor dashboard | `evidence/kitchen-floor.png` |
| CloudWatch dashboard and anomaly band/trigger | `evidence/cloudwatch-ops.png`, `evidence/cloudwatch-anomaly.png` |
| DevOps Guru insight and disabled state | `evidence/devops-guru.png`, `evidence/devops-guru-disabled.png` |
| SNS/Telegram ALARM and OK delivery | `evidence/notifications.png` |
| Cleanup output | `evidence/terraform-destroy.txt` |

### Cleanup checklist

- [ ] To tear down through Jenkins, use `DEPLOY_TARGET=kubernetes`, `DEPLOY_ACTION=eks-destroy`, and `CONFIRM_EKS_DESTROY=true` on `main`. This permanently deletes the PostgreSQL PVC/PV and EBS volume before destroying EKS; take any required backups first.
- [ ] If destroying manually, destroy `terraform/kubernetes` first, then remove any retained PostgreSQL PVC/PV and EBS volume, and finally destroy `terraform/cluster`.
- [ ] The previous kind state key `module14/fuchka-express-cloudnative/kind.tfstate` is separate and is not changed by the EKS migration; clean it up with the previous kind configuration if a local kind cluster still exists.
- [ ] Destroy `terraform/observability`; verify its EC2 instance, Lambda, alarms, dashboard, metric filter, log group, SNS subscriptions/topic, and Route 53 health check are removed.
- [ ] Set `enable_devops_guru=false`, apply, and verify tag-scoped coverage is disabled.
- [ ] Delete the SSM Telegram SecureString when no longer needed.
- [ ] Confirm the SNS email subscription and Telegram notifications no longer deliver.
- [ ] The Jenkins EKS teardown preserves the shared Terraform state bucket. Keep it if other workspaces use it; otherwise remove it manually only after saving any required state evidence.
- [ ] Add Terraform destroy output and resource-console screenshots to `evidence/`.

The EKS control plane, three `t3.small` workers, EBS volumes, EC2 instance, Lambda, alarms, DevOps Guru collection, and optional Route 53 health check can incur charges. Do not leave them running after the exercise.
