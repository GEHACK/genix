#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
data="$root/tmp/dev-monitoring"
vm_port=18428
grafana_port=3020
fake_port=19101

rm -rf "$data"
mkdir -p "$data"/{vm,grafana/data,grafana/logs,grafana/plugins,grafana/provisioning/datasources,grafana/provisioning/dashboards}

targets=""
for m in aaaa0001 bbbb0002 cccc0003; do
  targets+="      - targets: [127.0.0.1:$fake_port]
        labels: {__metrics_path__: /$m, host: team, machine: $m}
"
done
cat > "$data/scrape.yml" <<YAML
scrape_configs:
  - job_name: fake-typing
    scrape_interval: 15s
    static_configs:
$targets
YAML

cat > "$data/grafana/provisioning/datasources/vm.yml" <<YAML
apiVersion: 1
datasources:
  - name: VictoriaMetrics
    type: prometheus
    url: http://127.0.0.1:$vm_port
    isDefault: true
YAML

# The flake-pinned nixpkgs has no macOS cache for Grafana yet, so the registry nixpkgs is used.
# Set NIXPKGS=nixpkgs/<rev> to pick another one.
src=${NIXPKGS:-nixpkgs}
pkgs=$(nix build --no-link --print-out-paths "$src#grafana" "$src#victoriametrics" "$src#python3")
grafana=$(grep -- '-grafana-' <<<"$pkgs" | head -1)
vm=$(grep -i -- '-victoriametrics-' <<<"$pkgs" | head -1)
python=$(grep -- '-python3-' <<<"$pkgs" | head -1)

trap 'kill $(jobs -p) 2>/dev/null || true' EXIT

"$vm/bin/victoria-metrics" -httpListenAddr=127.0.0.1:$vm_port -storageDataPath="$data/vm" \
  -promscrape.config="$data/scrape.yml" -retentionPeriod=7d >"$data/vm.log" 2>&1 &
until curl -sf "http://127.0.0.1:$vm_port/health" >/dev/null; do sleep 0.5; done

"$python/bin/python3" "$root/scripts/dev-monitoring/fake-typing.py" $fake_port "http://127.0.0.1:$vm_port" \
  >"$data/fake.log" 2>&1 &

GF_PATHS_DATA="$data/grafana/data" GF_PATHS_LOGS="$data/grafana/logs" \
GF_PATHS_PLUGINS="$data/grafana/plugins" GF_PATHS_PROVISIONING="$data/grafana/provisioning" \
GF_SERVER_HTTP_ADDR=127.0.0.1 GF_SERVER_HTTP_PORT=$grafana_port \
GF_AUTH_ANONYMOUS_ENABLED=true GF_AUTH_ANONYMOUS_ORG_ROLE=Admin GF_AUTH_DISABLE_LOGIN_FORM=true \
GF_ANALYTICS_REPORTING_ENABLED=false GF_ANALYTICS_CHECK_FOR_UPDATES=false \
  "$grafana/bin/grafana" server --homepath "$grafana/share/grafana" >"$data/grafana.log" 2>&1 &

echo "Grafana:         http://127.0.0.1:$grafana_port (anonymous admin)"
echo "VictoriaMetrics: http://127.0.0.1:$vm_port"
echo "Fake machines aaaa0001 bbbb0002 cccc0003 send typing_keystrokes_total and typing_backspaces_total; the last hour is backfilled."
echo "Logs and data: $data. Ctrl-C stops everything."
wait
