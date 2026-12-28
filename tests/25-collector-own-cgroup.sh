#!/usr/bin/env bash
# The collector must see its own cgroup: the host's /sys/fs/cgroup hides its CPU
# limit, and Vector then sizes itself from the node's cores.
set -euo pipefail
source "$(dirname "$0")/helpers.sh"

if ! command -v yq >/dev/null; then
  echo "FAIL: yq is required for this test"
  exit 1
fi

daemonset() {
  render --set collector.env.COLLECTOR_SECRET=test123 "$@" --show-only templates/daemonset.yaml
}

assert_equal() {
  local actual="$1" expected="$2" message="$3"
  if [[ "$actual" != "$expected" ]]; then
    echo "FAIL: $message (expected: $expected, got: $actual)"
    exit 1
  fi
}

collector='.spec.template.spec.containers[] | select(.name == "collector")'
host='.spec.template.spec.containers[] | select(.name == "collector-host")'
volume='.spec.template.spec.volumes[] | select(.name == "cgroup")'
default=$(daemonset)
no_ebpf=$(daemonset --set ebpf.enabled=false)
no_beyla=$(daemonset --set beyla.enabled=false)
paths=$(daemonset --set 'collector.hostMounts.paths[0]=/var/www')

for output in "$default" "$no_ebpf" "$no_beyla" "$paths"; do
  assert_equal "$(echo "$output" | yq "[$collector | .volumeMounts[] | select(.mountPath | test(\"^/sys(/fs(/cgroup(/.*)?)?)?/?$\"))] | length")" 0 "Collector must not mount over /sys/fs/cgroup"
  assert_equal "$(echo "$output" | yq '[.spec.template.spec.containers[].volumeMounts[].name] - [.spec.template.spec.volumes[].name] | length')" 0 "Every volumeMount must name an existing volume"
done

# Host cgroups are read through the read-only /host mount.
assert_equal "$(echo "$default" | yq "$collector | .env[] | select(.name == \"SYSFS_ROOT\") | .value")" /host/sys "Collector must keep SYSFS_ROOT"
assert_equal "$(echo "$default" | yq "$collector | .volumeMounts[] | select(.mountPath == \"/host\") | .readOnly")" true "Collector must keep /host read-only"

assert_equal "$(echo "$default" | yq "$host | .volumeMounts[] | select(.mountPath == \"/sys/fs/cgroup\") | .name + \" \" + (.readOnly | tostring)")" "cgroup true" "collector-host must keep the cgroup mount"
assert_equal "$(echo "$default" | yq "$volume | .hostPath.path")" /sys/fs/cgroup "cgroup volume must be the host's"
assert_equal "$(echo "$no_ebpf" | yq "[$volume] | length")" 0 "No cgroup volume with eBPF off"
assert_equal "$(echo "$no_beyla" | yq "[$volume] | length")" 0 "No cgroup volume with the deprecated beyla.enabled=false"

pass
