# Fuchka Express Goes Cloud-Native

Module 14 lab: Jenkins CI/CD, a Terraform-managed local Kubernetes cluster, CloudWatch, Prometheus/Grafana, email notifications, and scoped DevOps Guru coverage.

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
  Prom --> Alertmanager[Alertmanager]
  Alertmanager --> Mail[Email]
  EC2 -. Owner-scoped tag .-> Guru[DevOps Guru]
```

The app and core Kubernetes objects live in `app/` and `terraform/kubernetes/`. `terraform/cluster/` creates a dedicated `10.20.0.0/16` VPC with two public `/24` subnets in separate Availability Zones, an Internet Gateway, and public routes, then provisions a Kubernetes 1.37 EKS control plane and three `t3.small` managed worker nodes in those subnets. No NAT gateways are created. Change `vpc_cidr` if this range overlaps a network connected to your AWS account. The small nodes may be resource-constrained for the full monitoring and application stack; increase `node_instance_type` if pods remain pending. `terraform/observability/` builds the EC2 CloudWatch Agent host, alarms, dashboard, and SNS email notifications.

## Mission 1: Pipeline makeover

The deployment pipeline is [app/Jenkinsfile](./app/Jenkinsfile). Configure its job as a **Multibranch Pipeline** so Declarative `when { branch 'main' }` works as intended. Configure a separate cleanup Multibranch Pipeline with Script Path `app/Jenkinsfile.remove`, restricted to `main`.

| Before | After | Why |
|---|---|---|
| No stage timeout or build retention | 60-minute timeout, timestamps, retain 10 builds, disable concurrent builds | Allow time for EKS provisioning and improve logs |
| Image, registry, and app values repeated in commands | Centralized in `environment {}` | One source of truth |
| Push/deploy were not explicitly branch-gated | `Push` and `Deploy` run only on `main`; `Test` runs on every branch | Safe PR/feature-branch validation |
| One deployment path | `DEPLOY_TARGET` offers `docker-compose` or `kubernetes` (EKS) | Choose the target without editing the pipeline |
| Deploy and teardown shared one parameterized pipeline | `app/Jenkinsfile.remove` is a separate, main-only cleanup pipeline for Compose and EKS | Keep routine deployment separate from destructive cleanup |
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
| `ses-smtp-username` | secret text | SES SMTP authentication for Kubernetes Alertmanager |
| `ses-smtp-password` | secret text | SES SMTP authentication for Kubernetes Alertmanager |
| `shop-ssh-key` | SSH private key | Compose deployment or shutdown on the EC2 host |

For the Compose target, define Jenkins global environment values `SHOP_HOST` (the Terraform EC2 `public_dns` output) and `SHOP_USER` (`ec2-user`). Set the EC2 `admin_cidr` Terraform variable to the Jenkins agent's fixed egress CIDR if using SSH; SSH ingress is disabled by default.

EKS network resources are created by Terraform in the cluster root. Remove any old Jenkins `TF_VAR_subnet_ids` or `TF_VAR_vpc_id` settings; neither is needed now. The two public subnets use the first two available Availability Zones in `AWS_REGION`, have public IPv4 auto-assignment enabled, and route through the created Internet Gateway. The Terraform outputs include the new VPC ID, subnet IDs, and Availability Zones. If an EKS cluster was already created in the former VPC, moving it requires replacing the cluster; back up any data and plan the migration before applying.

The EKS API endpoint is public and currently allows `0.0.0.0/0` as requested; restrict it with `TF_VAR_endpoint_public_access_cidrs` (a JSON list of trusted CIDRs, ideally the Jenkins agent's fixed egress CIDR) before using this beyond a lab. IAM authentication is still required.

Verify `muntaseri@gmail.com` as an SES email identity in `us-east-1`, and create SES SMTP credentials in that region. These SMTP credentials are separate from AWS access keys; store their username and password in Jenkins Secret Text credentials with IDs `ses-smtp-username` and `ses-smtp-password`. The default SMTP endpoint is `email-smtp.us-east-1.amazonaws.com:587`; set `TF_VAR_smtp_smarthost` if using another SES region. If SES is still in its sandbox, verify the recipient address or request production access.

The agent needs Docker, Terraform 1.10+, AWS CLI, kubectl, and AWS credentials. The AWS credential needs access to the Terraform S3 state files, CloudWatch metric publishing/logs, EC2 `DescribeVolumes`, and permission to create/manage VPCs, subnets, Internet Gateways, route tables, EKS, IAM roles/policies, KMS keys, EKS add-ons, and the required `iam:PassRole` operations. The EBS CSI role also needs permission to delete the database volume during teardown. The EKS cluster grants the Terraform caller administrator access through an EKS access entry. The Jenkins AWS credential must be available to PR builds too because the `post` block publishes metrics for every result.

## Mission 2: Kubernetes kitchen

The EKS cluster and managed node group are managed by Terraform in `terraform/cluster/`; their state key is `module14/fuchka-express-cloudnative/eks.tfstate`. Workload and chart state is separate at `module14/fuchka-express-cloudnative/kubernetes.tfstate`. Both use S3 native lockfiles. The Observability root has a third key, `module14/fuchka-express-cloudnative/observability.tfstate`; none reuse the Module 13 key. The former kind state key `module14/fuchka-express-cloudnative/kind.tfstate` is not migrated or deleted by this change.

Create an encrypted, versioned S3 state bucket with public access blocked before running Terraform. Set `TF_STATE_BUCKET` and `AWS_REGION` in Jenkins. For local setup:

```sh
export TF_STATE_BUCKET='your-terraform-state-bucket'
export AWS_REGION='us-east-1'

terraform -chdir=terraform/cluster init \
  -backend-config="bucket=$TF_STATE_BUCKET" \
  -backend-config="region=$AWS_REGION"
terraform -chdir=terraform/cluster apply -var="aws_region=$AWS_REGION"
aws eks update-kubeconfig \
  --region "$AWS_REGION" \
  --name "$(terraform -chdir=terraform/cluster output -raw cluster_name)"
terraform -chdir=terraform/cluster output vpc_id
terraform -chdir=terraform/cluster output public_subnet_ids
```

Supply the database password and SES SMTP credentials through Jenkins Credentials (or secure environment variables locally); never commit them. Set `TF_VAR_notification_email` or `TF_VAR_smtp_from` only if you want to use an address other than `muntaseri@gmail.com`. Jenkins generates a temporary kubeconfig with `aws eks update-kubeconfig` using its AWS credential; no kubeconfig file credential is required. The Kubernetes root configures Alertmanager to send firing and resolved notifications through SES email and creates:

- Namespace `fuchka-muntaseri`, app ConfigMap, and a DB Secret.
- Frontend/backend Deployments and Services; the frontend is NodePort 30080.
- PostgreSQL StatefulSet with an encrypted `gp3` EBS volume provisioned by the EBS CSI add-on and EKS Pod Identity.
- Backend liveness/readiness probes at `/health`.
- CPU/memory requests and limits on all application containers.
- Backend HPA: CPU 70%, 2–5 replicas.
- metrics-server, kube-prometheus-stack, the Kitchen Floor dashboard, and a restart PrometheusRule routed to Alertmanager/email.

Terraform's `sensitive` marking prevents accidental CLI display, but Kubernetes Secrets and SES SMTP credentials are still present in Terraform state. Protect the S3 bucket, encrypt it, restrict access, and do not publish state files.

The deployment pipeline with `DEPLOY_TARGET=kubernetes` applies `terraform/cluster` and `terraform/kubernetes` with the short Git SHA as `image_tag`, generates an EKS kubeconfig from the Jenkins AWS credential, then waits for backend and frontend rollouts. On a rollout error it runs `kubectl rollout undo` for both deployments and fails the build.

Use the separate cleanup job's **Build with Parameters** action to remove a stack. Select `REMOVE_TARGET=docker-compose` to run `docker compose down` on the EC2 host without `-v`; the named PostgreSQL data volume is preserved, and the deployed directory and `.env` must still exist. Select `REMOVE_TARGET=kubernetes` with `CONFIRM_EKS_DESTROY=true` to remove the Kubernetes workload and database PVC, change its retained PV reclaim policy so the EBS volume is deleted, wait for that deletion, then destroy the Kubernetes and EKS Terraform roots. It requires the AWS, Terraform state bucket, database-password, and SES SMTP credentials. If cleanup fails, the pipeline stops before destroying EKS. The Terraform state bucket is preserved. PostgreSQL data cannot be recovered; take a backup first. The cleanup job defaults to the disabled `REMOVE_TARGET=none`; choosing none now fails validation with instructions instead of silently skipping the cleanup stage. Run the job from `main`.

<details>
<summary>Terraform destroy screenshots</summary>

![EKS Terraform destroy completed with 51 resources destroyed](screenshots/cleanup-1.jpg)

![Observability Terraform destroy confirmation and completion](screenshots/cleanup-2.jpg)

</details>

Check metrics and access the app:

```sh
kubectl top nodes
kubectl top pods -n fuchka-muntaseri
kubectl get hpa -n fuchka-muntaseri
kubectl port-forward -n fuchka-muntaseri service/frontend 8080:80
```

Open `http://127.0.0.1:8080`. The page retains Montaser's Tetul Special and shows “served from Kubernetes”.

For the scale test, ensure `kubectl` is configured for the EKS cluster, then run:

```sh
LOAD_DURATION=5m CONCURRENCY=50 ./scripts/hpa-load-test.sh
```

The script creates a temporary load-generator Job inside EKS and sends requests to the backend using in-cluster service DNS; the load does not originate from your PC, and no local `hey` install or port-forward is needed. Your PC still runs `kubectl` to start and clean up the Job and capture the HPA watch. The default load lasts **5 minutes** at concurrency 50; adjust `LOAD_DURATION` and `CONCURRENCY` as needed. Allow at least 90 seconds after the load for scale-down. Some application and cluster screenshots are included below; capture the dedicated scale-test output and Grafana panels in `evidence/`.

### Captured EKS screenshots

<details>
<summary>Application, cluster, and kubectl screenshots</summary>

![Fuchka Express running on Kubernetes](screenshots/frontend-browser.jpg)

![EKS frontend service details](screenshots/frontend.jpg)

![EKS workload status overview](screenshots/k8s-status.jpg)

![EKS cluster resources running](screenshots/awa-mail4.jpg)

![PostgreSQL StatefulSet ready](screenshots/db-statefulstate.jpg)

![EKS add-ons active](screenshots/addons.jpg)

![kubectl node, pod, and HPA metrics](screenshots/kubectl-info.jpg)

![In-cluster HPA load-generator Job running](screenshots/hpa-load.jpg)

</details>

## Mission 3: CloudWatch eyes

`terraform/observability/` creates:

- A `t3.micro` EC2 instance with `Owner=muntaseri`, no inbound ports by default, an IAM instance profile, and no server-side access keys. Check current Free Tier eligibility for the AWS account and region.
- CloudWatch Agent installation/configuration from user data for memory %, disk %, swap %, and Docker JSON logs.
- `/fuchka/muntaseri/backend` with 7-day retention and an `ERROR` metric filter (`FuchkaErrors`).
- `Fuchka-Ops-muntaseri` with CPU, memory, disk, error-count, and last-20-error Logs Insights widgets.
- SNS email subscription for CloudWatch alarm and OK notifications.

Backend error logs are prefixed with `ERROR` so the CloudWatch metric filter and Logs Insights widget can find them.

### Captured CloudWatch dashboard

The dashboard screenshot shows CPU activity; memory, disk, and error widgets had no data at capture time.

![Fuchka CloudWatch operations dashboard](screenshots/cloudwatch-dash.jpg)

SNS email subscriptions require the recipient to confirm the subscription.

### Captured CloudWatch notifications

These emails show alarms in the OK state after missing data was treated as non-breaching; they do not show threshold-breach transitions.

<details>
<summary>CloudWatch error and disk alarm emails</summary>

![Fuchka backend error alarm OK notification](screenshots/aws-mail.jpg)

![Fuchka disk alarm OK notification](screenshots/aws-mail3.jpg)

</details>

Initialize the Observability root with the separate S3 backend key. Its `notification_email` defaults to `muntaseri@gmail.com`; confirm the SNS subscription email after applying. Set `admin_cidr` only if Compose-over-SSH is needed. The `health_check_fqdn` variable enables a Route 53 HTTPS health check and alarm; it defaults to empty because a real public hostname is required.

## Missions 4–5: Monitoring and alarm bells

The `kube-prometheus-stack` Helm release includes Prometheus/Grafana and a PrometheusRule for backend restarts. Grafana's provisioned **Kitchen Floor** dashboard tracks node readiness, CPU/memory by pod, restarts, and backend HPA replicas. Alertmanager sends both firing and resolved notifications to `muntaseri@gmail.com` through SES SMTP.

![Kitchen Floor Grafana dashboard showing node health, pod metrics, and backend HPA replicas](screenshots/kitchen-dash.jpg)

Terraform also defines CPU (>80% for five one-minute periods), disk (>85%), backend errors (>5 per minute), Route 53 health-check failure (when a hostname is provided), the `Fuchka-<github-username>-Shop-On-Fire` composite alarm (CPU **and** errors), and SNS ALARM/OK actions. The main-branch failure alarm uses a Jenkins-published `PipelineFailureStreak` metric so it can signal three consecutive failures rather than three failures in an arbitrary time bucket.

![Shop-On-Fire composite alarm OK notification](screenshots/on-fire.jpg)

Capture `kubectl top`, `kubectl get hpa -w`, Grafana, CloudWatch alarm transitions, and SNS/Alertmanager email alarm and recovery messages in `evidence/` after running the lab.

## Mission 6: AI watchman

The `Fuchka-...-CPU-Anomaly` alarm uses `ANOMALY_DETECTION_BAND(cpu, 2)`. First generate ordinary application activity for several hours so CloudWatch can learn a baseline, then generate a brief high-concurrency spike with `hey` against the EC2-hosted app. Record the normal interval, spike, grey band, and alarm transition in screenshots.

A fixed CPU threshold is not workload-aware: a threshold high enough to tolerate a predictable rush can miss a smaller but unusual deviation, while a lower static threshold can alert during ordinary busy periods. The anomaly band compares current behavior with the learned pattern instead.

This notification shows the anomaly alarm entering OK because no datapoints were received; it does not demonstrate an anomaly trigger.

![CPU anomaly alarm OK notification](screenshots/cpu-anomaly.jpg)

DevOps Guru is controlled by `enable_devops_guru` (default `false` to avoid unexpected charges). Set it to `true` for the lab and apply; the collection selects only resources tagged `DevOps-Guru-Owner=muntaseri`. The EC2 also has the required `Owner=muntaseri` tag. The AWS API requires the `DevOps-Guru-` prefix on tag-collection keys, so this dedicated tag scopes coverage to the same owner value instead of enabling account-wide analysis. Allow baseline data, run a controlled failure, capture an insight if one appears, then set the variable to `false` and apply to disable the collection. DevOps Guru may show no insight until it has enough baseline data.

## Mission 7: CI/CD monitoring and DORA

Jenkins publishes `PipelineDuration` (seconds), `PipelineSuccess` (1/0), `DeploymentCount`, and `PipelineFailureStreak` with `Job` and `Branch` dimensions. The CloudWatch alarm fires when the `main` failure streak reaches three.

No Jenkins instance/build history was available in this workspace, so the required 10-run experiment and DORA measurements have **not** been performed. Fill this table using actual build/deployment history; do not treat blanks as zero:

<details>
<summary>Jenkins CloudWatch alarm email</summary>

This screenshot shows the main-branch failure-streak alarm in the OK state after missing data was treated as non-breaching.

![Jenkins failure-streak alarm OK notification](screenshots/aws-mail2.jpg)

</details>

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
4. Docker, database, AWS, and SES SMTP configuration is supplied through Jenkins Credentials rather than committed secrets; Jenkins creates kubeconfig temporarily with AWS CLI.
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

### Evidence: captured and pending

| Evidence | Status / file |
|---|---|
| `kubectl top nodes` and pods | Captured: [kubectl-info.jpg](./screenshots/kubectl-info.jpg) |
| App and EKS resources | Captured: [frontend-browser.jpg](./screenshots/frontend-browser.jpg), [frontend.jpg](./screenshots/frontend.jpg), [k8s-status.jpg](./screenshots/k8s-status.jpg), [awa-mail4.jpg](./screenshots/awa-mail4.jpg), [db-statefulstate.jpg](./screenshots/db-statefulstate.jpg), [addons.jpg](./screenshots/addons.jpg) |
| HPA scale-up/down and `kubectl get hpa -w` | Watch output: [kubectl-get-hpa-watch.txt](./scripts/evidence/kubectl-get-hpa-watch.txt); scale-up/down: [Kitchen Floor dashboard](./screenshots/kitchen-dash.jpg); load Job: [hpa-load.jpg](./screenshots/hpa-load.jpg) |
| Kitchen Floor dashboard | Captured: [kitchen-dash.jpg](./screenshots/kitchen-dash.jpg) |
| CloudWatch dashboard and anomaly band/trigger | Dashboard captured: [cloudwatch-dash.jpg](./screenshots/cloudwatch-dash.jpg); anomaly band/trigger still pending (`evidence/cloudwatch-anomaly.png`) |
| DevOps Guru insight and disabled state | Pending: `evidence/devops-guru.png`, `evidence/devops-guru-disabled.png` |
| CloudWatch SNS OK email examples | Captured: [error alarm](./screenshots/aws-mail.jpg), [Jenkins alarm](./screenshots/aws-mail2.jpg), [disk alarm](./screenshots/aws-mail3.jpg), [composite alarm](./screenshots/on-fire.jpg), [CPU anomaly alarm](./screenshots/cpu-anomaly.jpg) |
| SNS and Alertmanager email ALARM/OK transitions | Pending: `evidence/notifications.png`; the captured AWS emails show OK after missing data, not threshold breaches |
| Cleanup output | Captured: [EKS cluster destroy](./screenshots/cleanup-1.jpg), [observability destroy](./screenshots/cleanup-2.jpg); text output pending (`evidence/terraform-destroy.txt`) |

### Cleanup checklist

- [ ] To tear down through Jenkins, run the separate cleanup job on `main` with `REMOVE_TARGET=kubernetes` and `CONFIRM_EKS_DESTROY=true`. This permanently deletes the PostgreSQL PVC/PV and EBS volume before destroying EKS; take any required backups first.
- [ ] If destroying manually, destroy `terraform/kubernetes` first, then remove any retained PostgreSQL PVC/PV and EBS volume, and finally destroy `terraform/cluster`.
- [ ] The previous kind state key `module14/fuchka-express-cloudnative/kind.tfstate` is separate and is not changed by the EKS migration; clean it up with the previous kind configuration if a local kind cluster still exists.
- [ ] Destroy `terraform/observability`; verify its EC2 instance, alarms, dashboard, metric filter, log group, SNS subscription/topic, and Route 53 health check are removed.
- [ ] Set `enable_devops_guru=false`, apply, and verify tag-scoped coverage is disabled.
- [ ] Confirm CloudWatch SNS and Kubernetes Alertmanager email delivery.
- [ ] The Jenkins EKS teardown preserves the shared Terraform state bucket. Keep it if other workspaces use it; otherwise remove it manually only after saving any required state evidence.
- [ ] Add Terraform destroy output and resource-console screenshots to `evidence/`.

The EKS control plane, three `t3.small` workers, EBS volumes, EC2 instance, alarms, DevOps Guru collection, and optional Route 53 health check can incur charges. Do not leave them running after the exercise.
