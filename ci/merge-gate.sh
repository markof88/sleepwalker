#!/usr/bin/env bash
# Merge rule C (PLAN.md, agent standard point 7). Runs as the required check "merge-gate".
#  - PR changes anything outside platform/namespaces/  -> pass here; CODEOWNERS review decides.
#  - PR changes only namespace requests:
#      strict shape check fails -> fail (blocked, no human override)
#      Kyverno says "standard"  -> pass (auto-merge may go ahead)
#      otherwise                -> pass only with a current approval from someone with write access
# The policies and this script cannot be changed by a namespace-only PR, because they are code-owned.
set -euo pipefail
: "${REPO:?}" "${PR:?}" "${HEAD_SHA:?}" "${AUTHOR:?}"
K=${KYVERNO:-kyverno}
root=$(git rev-parse --show-toplevel)

ns=(); other=0; removed=0
while read -r st f; do
  case "$f" in
    platform/namespaces/.gitkeep) other=1 ;;
    platform/namespaces/*) case "$st" in removed|renamed) removed=1 ;; *) ns+=("$f") ;; esac ;;
    *) other=1 ;;
  esac
done < <(gh api --paginate "repos/$REPO/pulls/$PR/files" --jq '.[] | "\(.status) \(.filename)"')
if [ "$other" = 1 ]; then echo "PR changes code-owned files: code owner review decides."; exit 0; fi

# Shape: one TeamNamespace per file, named <name>.yaml, in namespace clusters. Nothing else may enter
# the folder (the Argo CD project also allows only this kind).
for f in ${ns[@]+"${ns[@]}"}; do
  n=$(yq ea '[.] | length' "$root/$f")
  read -r av kind name nsx < <(yq '[.apiVersion, .kind, .metadata.name, .metadata.namespace] | join(" ")' "$root/$f")
  if [ "$n" != 1 ] || [ "$av" != platform.sleepwalker.dev/v1alpha1 ] || [ "$kind" != TeamNamespace ] \
     || [ "$nsx" != clusters ] || [ "$(basename "$f")" != "$name.yaml" ]; then
    echo "BLOCKED: $f must hold exactly one TeamNamespace in namespace clusters, file named <name>.yaml"; exit 1
  fi
done

standard=0
if [ "$removed" = 0 ] && [ "${#ns[@]}" -gt 0 ]; then
  t=$(mktemp -d); mkdir -p "$t/crds" "$t/req"
  cp "$root"/policies/requests/tests/crds/*.yaml "$t/crds/"
  { echo "apiVersion: cli.kyverno.io/v1alpha1"; echo "kind: ClusterResource"; echo "metadata: {name: live}";
    echo "spec:"; echo "  crds: [crds/teamnamespaces.yaml, crds/workloadclusters.yaml]"; echo "  resources:"
    for c in "$root"/platform/clusters/*.yaml; do yq -o=json -I=0 '.' "$c" | sed 's/^/    - /'; done
  } > "$t/clusterresources.yaml"
  names=(); for f in "${ns[@]}"; do cp "$root/$f" "$t/req/"; names+=("$(yq '.metadata.name' "$root/$f")"); done
  list=$(IFS=,; echo "${names[*]}")
  cat > "$t/kyverno-test.yaml" <<YAML
apiVersion: cli.kyverno.io/v1alpha1
kind: Test
metadata: {name: merge-gate}
policies: [$root/policies/requests/namespace-request-allowed.yaml, $root/policies/requests/namespace-request-standard.yaml]
resources: [$(ls "$t"/req/*.yaml | paste -sd, -)]
clusterResources: [clusterresources.yaml]
results:
  - {isValidatingPolicy: true, kind: TeamNamespace, policy: namespace-request-allowed, result: pass, resources: [$list]}
YAML
  if ! "$K" test "$t" >"$t/allowed.txt" 2>&1; then cat "$t/allowed.txt"; echo "BLOCKED: request breaks a hard rule"; exit 1; fi
  echo "  - {isValidatingPolicy: true, kind: TeamNamespace, policy: namespace-request-standard, result: pass, resources: [$list]}" >> "$t/kyverno-test.yaml"
  if "$K" test "$t" >"$t/std.txt" 2>&1; then standard=1; else grep -E "Fail|Want" "$t/std.txt" || true; fi
fi
if [ "$standard" = 1 ]; then echo "STANDARD request: no human needed."; exit 0; fi

# Needs a human: latest review per user, APPROVED on the current head commit, write access, not the author.
while read -r user state sha; do
  [ "$state" = APPROVED ] && [ "$sha" = "$HEAD_SHA" ] && [ "$user" != "$AUTHOR" ] || continue
  perm=$(gh api "repos/$REPO/collaborators/$user/permission" --jq .permission)
  case "$perm" in admin|maintain|write) echo "NEEDS HUMAN: approved by $user ($perm)."; exit 0 ;; esac
done < <(gh api --paginate "repos/$REPO/pulls/$PR/reviews" --jq '.[] | select(.state != "COMMENTED") | "\(.user.login) \(.state) \(.commit_id)"' | awk '{last[$1]=$0} END {for (u in last) print last[u]}')
echo "NEEDS HUMAN: not a standard request. Waiting for an approval from someone with write access."; exit 1
