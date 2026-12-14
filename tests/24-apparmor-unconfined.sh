#!/usr/bin/env bash
# securityContext.appArmorUnconfined runs both containers with the AppArmor
# profile Unconfined. It is off by default, so existing installs don't change.
set -euo pipefail
source "$(dirname "$0")/helpers.sh"

if ! command -v yq >/dev/null; then
  echo "FAIL: yq is required for this test"
  exit 1
fi

containers() {
  render --set collector.env.COLLECTOR_SECRET=test123 "$@" --show-only templates/daemonset.yaml |
    yq -o=json -I=0 '.spec.template.spec.containers[] | {"name": .name, "securityContext": .securityContext}'
}

assert_equal() {
  local actual="$1" expected="$2" message="$3"
  if [[ "$actual" != "$expected" ]]; then
    echo "FAIL: $message (expected: $expected, got: $actual)"
    exit 1
  fi
}

# Off by default: neither container gets a profile, and their security contexts stay as they were.
default=$(containers)
assert_not_contains "$default" 'appArmorProfile' "No container may set appArmorProfile by default"
assert_equal "$default" '{"name":"collector","securityContext":{"runAsNonRoot":false,"runAsUser":0,"privileged":false}}
{"name":"collector-host","securityContext":{"privileged":true}}' "Default security contexts must not change"

# On: both containers are Unconfined and keep their other settings.
unconfined=$(containers --set securityContext.appArmorUnconfined=true)
assert_equal "$unconfined" '{"name":"collector","securityContext":{"runAsNonRoot":false,"runAsUser":0,"privileged":false,"appArmorProfile":{"type":"Unconfined"}}}
{"name":"collector-host","securityContext":{"appArmorProfile":{"type":"Unconfined"},"privileged":true}}' "Both containers must run Unconfined"

# The deprecated securityContext.beyla key gets the profile too. privileged=false
# tells its output apart from the securityContext.ebpf default.
beyla=$(containers --set securityContext.appArmorUnconfined=true --set securityContext.beyla.privileged=false)
assert_equal "$(echo "$beyla" | yq -p=json -o=json -I=0 'select(.name == "collector-host") | .securityContext')" '{"appArmorProfile":{"type":"Unconfined"},"privileged":false}' "collector-host must run Unconfined with securityContext.beyla"

# A quoted "false" keeps AppArmor on.
quoted=$(containers --set-string securityContext.appArmorUnconfined=false)
assert_not_contains "$quoted" 'appArmorProfile' "A quoted \"false\" must not turn the profile off"

# The flag replaces a profile set by hand, so no Localhost fields are left over.
replaced=$(containers --set securityContext.appArmorUnconfined=true \
  --set securityContext.ebpf.appArmorProfile.type=Localhost \
  --set securityContext.ebpf.appArmorProfile.localhostProfile=custom)
assert_equal "$(echo "$replaced" | yq -p=json -o=json -I=0 'select(.name == "collector-host") | .securityContext.appArmorProfile')" '{"type":"Unconfined"}' "The flag must replace a hand-set appArmorProfile"

# With eBPF off, only the collector container renders, and it is Unconfined.
no_ebpf=$(containers --set securityContext.appArmorUnconfined=true --set ebpf.enabled=false)
assert_equal "$no_ebpf" '{"name":"collector","securityContext":{"runAsNonRoot":false,"runAsUser":0,"privileged":false,"appArmorProfile":{"type":"Unconfined"}}}' "Collector must run Unconfined with eBPF off"

pass
