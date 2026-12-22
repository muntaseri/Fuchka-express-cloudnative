#!/usr/bin/env bash
set -euo pipefail

namespace="${KUBE_NAMESPACE:-fuchka-muntaseri}"
duration="${LOAD_DURATION:-5m}"
concurrency="${CONCURRENCY:-50}"
output="${HPA_WATCH_OUTPUT:-evidence/kubectl-get-hpa-watch.txt}"
load_image="${LOADGEN_IMAGE:-curlimages/curl:8.12.1}"
backend_url="http://backend.${namespace}.svc.cluster.local:3000/api/status"

case "$duration" in
  *s) duration_value="${duration%s}"; duration_unit="s" ;;
  *m) duration_value="${duration%m}"; duration_unit="m" ;;
  *h) duration_value="${duration%h}"; duration_unit="h" ;;
  *) echo "LOAD_DURATION must be a positive number followed by s, m, or h (for example 5m)." >&2; exit 2 ;;
esac

case "$duration_value" in
  ''|*[!0-9]*) echo "LOAD_DURATION must contain a positive integer." >&2; exit 2 ;;
esac

case "$concurrency" in
  ''|*[!0-9]*) echo "CONCURRENCY must be a positive integer." >&2; exit 2 ;;
esac

if [ "$duration_value" -lt 1 ] || [ "$concurrency" -lt 1 ]; then
  echo "LOAD_DURATION and CONCURRENCY must be greater than zero." >&2
  exit 2
fi

case "$duration_unit" in
  s) duration_seconds="$duration_value" ;;
  m) duration_seconds=$((duration_value * 60)) ;;
  h) duration_seconds=$((duration_value * 3600)) ;;
esac

command -v kubectl >/dev/null || { echo "kubectl is required." >&2; exit 1; }
mkdir -p "$(dirname "$output")"

job_name="hpa-load-$(date +%s)-$$"
job_created=false
kubectl get hpa -n "$namespace" -w >"$output" 2>&1 &
watch_pid=$!

cleanup() {
  local exit_status=$?
  trap - EXIT

  if [ "$job_created" = true ]; then
    if ! kubectl delete job "$job_name" -n "$namespace" --ignore-not-found=true --wait=true; then
      echo "Could not delete load test Job $job_name." >&2
      exit_status=1
    fi
  fi

  if kill -0 "$watch_pid" 2>/dev/null; then
    if ! kill "$watch_pid"; then
      echo "Could not stop HPA watch process $watch_pid." >&2
      exit_status=1
    else
      local watch_status=0
      wait "$watch_pid" || watch_status=$?
      if [ "$watch_status" -ne 143 ] && [ "$watch_status" -ne 0 ]; then
        echo "HPA watch process exited with status $watch_status." >&2
        exit_status="$watch_status"
      fi
    fi
  fi

  exit "$exit_status"
}
trap cleanup EXIT

load_command='
set -eu
duration_seconds="$1"
concurrency="$2"
url="$3"
duration_label="$4"
worker=0

attempt=0
until curl --fail --silent --max-time 5 "$url" >/dev/null; do
  attempt=$((attempt + 1))
  if [ "$attempt" -ge 30 ]; then
    echo "Backend service did not become reachable: $url" >&2
    exit 1
  fi
  sleep 2
done

deadline=$(( $(date +%s) + duration_seconds ))
while [ "$worker" -lt "$concurrency" ]; do
  (
    while [ "$(date +%s)" -lt "$deadline" ]; do
      curl --silent --output /dev/null --max-time 10 "$url" || true
    done
  ) &
  worker=$((worker + 1))
done

wait
echo "Load finished after $duration_label"
'

printf 'Creating in-cluster load Job: duration=%s concurrency=%s namespace=%s\n' \
  "$duration" "$concurrency" "$namespace"
kubectl create job "$job_name" \
  -n "$namespace" \
  --image="$load_image" \
  -- /bin/sh -c "$load_command" hpa-load "$duration_seconds" "$concurrency" "$backend_url" "$duration"
job_created=true

wait_timeout=$((duration_seconds + 120))
if ! kubectl wait --for=condition=complete "job/$job_name" \
  -n "$namespace" --timeout="${wait_timeout}s"; then
  echo "Load Job failed or timed out; recent logs:" >&2
  if ! kubectl logs "job/$job_name" -n "$namespace" >&2; then
    echo "Load Job logs are not available; inspect the pod events in EKS." >&2
  fi
  exit 1
fi

kubectl logs "job/$job_name" -n "$namespace"
sleep 90
printf 'HPA watch saved to %s\n' "$output"
