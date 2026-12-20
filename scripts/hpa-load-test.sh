#!/usr/bin/env bash
set -euo pipefail

namespace="${KUBE_NAMESPACE:-fuchka-muntaseri}"
duration="${LOAD_DURATION:-5m}"
concurrency="${CONCURRENCY:-50}"
url="${BACKEND_URL:-http://127.0.0.1:3000/api/status}"
output="${HPA_WATCH_OUTPUT:-evidence/kubectl-get-hpa-watch.txt}"

command -v kubectl >/dev/null || { echo "kubectl is required." >&2; exit 1; }
command -v hey >/dev/null || { echo "hey is required; install it before running this test." >&2; exit 1; }
mkdir -p "$(dirname "$output")"

kubectl get hpa -n "$namespace" -w >"$output" 2>&1 &
watch_pid=$!
kubectl port-forward -n "$namespace" service/backend 3000:3000 >/tmp/fuchka-backend-port-forward.log 2>&1 &
port_forward_pid=$!
cleanup() {
  for process_id in "$watch_pid" "$port_forward_pid"; do
    if kill -0 "$process_id" 2>/dev/null; then
      if ! kill "$process_id"; then
        echo "Could not stop background process $process_id." >&2
        return 1
      fi
      exit_status=0
      wait "$process_id" || exit_status=$?
      if [ "$exit_status" -ne 143 ] && [ "$exit_status" -ne 0 ]; then
        echo "Background process $process_id exited with status $exit_status." >&2
        return "$exit_status"
      fi
    fi
  done
}
trap cleanup EXIT

sleep 2
curl --fail --silent "$url" >/dev/null
hey -z "$duration" -c "$concurrency" "$url"
sleep 90
printf 'HPA watch saved to %s\\n' "$output"
