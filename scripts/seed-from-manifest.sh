#!/usr/bin/env bash
#
# Seeds OpenBao from a consolidated secrets manifest in one pass, instead of
# calling `openbao.sh seed` once per key by hand. Same reasoning as
# openbao.sh/talos.sh - one file, one entry point.
#
# The manifest is a plain YAML map: top-level keys are OpenBao KV paths,
# each nested key is a field name at that path, and its value is the secret
# itself:
#
#   secret/argocd/github-app:
#     id: "1234567"
#     installationId: "7654321"
#     privateKey: |
#       -----BEGIN PRIVATE KEY-----
#       ...
#   secret/observability/loki/common:
#     loki.gateway.basicAuth.password: "..."
#
# Never written to disk anywhere else - each value is read straight out of
# the manifest and piped into `openbao.sh seed`'s stdin, the same
# stdin-only contract that script already uses.
#
# Usage:
#   ./seed-from-manifest.sh <manifest> <cluster-dir> [env-filter]
#
#   manifest     path to the consolidated secrets YAML file
#                (default: $HOME/deployment-center-secrets.yaml)
#   cluster-dir  same as openbao.sh - the directory you'd apply this cluster
#                from
#   env-filter   optional. Only seed KV paths ending in this string, plus
#                anything under secret/argocd/ (always included, since
#                those are needed regardless of which env is being seeded).
#                Omit to seed every path in the manifest.
#
# Get it:
#   curl -fsSL https://raw.githubusercontent.com/hovorka-labs/iac-modules/main/scripts/seed-from-manifest.sh -o seed-from-manifest.sh
#   chmod +x seed-from-manifest.sh
#
# Requires: yq (mikefarah/yq), jq, and openbao.sh in the same directory.
#
# Env vars: same as openbao.sh (OPENBAO_TOKEN is required; see that
# script's own header for the rest) - this script just drives it.

set -euo pipefail

MANIFEST="${1:-$HOME/deployment-center-secrets.yaml}"
CLUSTER_DIR="${2:?usage: $0 <manifest> <cluster-dir> [env-filter]}"
ENV_FILTER="${3:-}"
SEED_SCRIPT="$(cd "$(dirname "$0")" && pwd)/openbao.sh"

yq -o=json '.' "$MANIFEST" \
  | jq -r --arg env "$ENV_FILTER" '
      to_entries[]
      | select($env == "" or (.key | test($env + "$")) or (.key | test("^secret/argocd/")))
      | .key as $path
      | .value | to_entries[]
      | [$path, .key] | @tsv
    ' \
  | while IFS=$'\t' read -r kv_path key; do
      echo "Seeding $kv_path ($key)"
      # $(...) strips the trailing newline yq's scalar printer always adds -
      # left in, it would land inside the seeded value itself and corrupt
      # anything that gets parsed strictly downstream (numeric IDs, etc.).
      value="$(yq -r ".[\"$kv_path\"][\"$key\"]" "$MANIFEST")"
      printf '%s' "$value" | "$SEED_SCRIPT" seed "$CLUSTER_DIR" "$kv_path" "$key"
    done
