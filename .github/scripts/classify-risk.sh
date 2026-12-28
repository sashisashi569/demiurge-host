#!/usr/bin/env bash
set -euo pipefail

export NIX_CONFIG="${NIX_CONFIG:-experimental-features = nix-command flakes}"

base_ref="${1:-origin/${GITHUB_BASE_REF:-master}}"
head_ref="${2:-HEAD}"
policy_file="${POLICY_FILE:-.github/upgrade-policy.yml}"

base_sha="$(git rev-parse "$base_ref")"
head_sha="$(git rev-parse "$head_ref")"

tmp_dir="$(mktemp -d)"
cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

mkdir -p "$tmp_dir/base" "$tmp_dir/head"
git archive "$base_sha" | tar -x -C "$tmp_dir/base"
git archive "$head_sha" | tar -x -C "$tmp_dir/head"

yq_bin="$(nix build "path:$tmp_dir/base#yq" --no-link --print-out-paths 2>/dev/null)/bin/yq"
policy_json="$("$yq_bin" -o=json "$policy_file")"
policy="$tmp_dir/policy.json"
printf '%s\n' "$policy_json" > "$policy"

high=0
reasons=()

add_reason() {
  reasons+=("$1")
  high=1
}

changed_files="$(git diff --name-only "$base_sha" "$head_sha")"
non_lock_changes="$(printf '%s\n' "$changed_files" | grep -v -x 'flake.lock' | grep -v '^$' || true)"
if [ -n "$non_lock_changes" ]; then
  add_reason "changes outside flake.lock: $(printf '%s' "$non_lock_changes" | tr '\n' ' ')"
fi

old_lock="$tmp_dir/base/flake.lock"
new_lock="$tmp_dir/head/flake.lock"

if [ ! -f "$old_lock" ] || [ ! -f "$new_lock" ]; then
  add_reason "flake.lock missing in base or head"
fi

get_inputs() {
  jq -r '.nodes.root.inputs // {} | keys[]' "$1"
}

input_changed() {
  local input="$1" old_file="$2" new_file="$3"
  local old_node new_node old_obj new_obj
  old_node="$(jq -r --arg n "$input" '.nodes.root.inputs[$n] // empty' "$old_file")"
  new_node="$(jq -r --arg n "$input" '.nodes.root.inputs[$n] // empty' "$new_file")"
  [ "$old_node" = "$new_node" ] || return 0
  [ -n "$old_node" ] || return 1
  old_obj="$(jq -S --arg n "$old_node" '.nodes[$n] // null' "$old_file")"
  new_obj="$(jq -S --arg n "$new_node" '.nodes[$n] // null' "$new_file")"
  [ "$old_obj" != "$new_obj" ]
}

validate_source() {
  local input="$1" file="$2" expected_owner expected_repo expected_ref node
  expected_owner="$(jq -r --arg n "$input" '.expected_sources[$n].owner // empty' "$policy")"
  expected_repo="$(jq -r --arg n "$input" '.expected_sources[$n].repo // empty' "$policy")"
  expected_ref="$(jq -r --arg n "$input" '.expected_sources[$n].ref // empty' "$policy")"
  [ -n "$expected_owner" ] && [ -n "$expected_repo" ] && [ -n "$expected_ref" ] || return 1
  node="$(jq -r --arg n "$input" '.nodes.root.inputs[$n] // empty' "$file")"
  [ -n "$node" ] || return 1
  jq -e --arg n "$node" --arg owner "$expected_owner" --arg repo "$expected_repo" --arg ref "$expected_ref" '
    (.nodes[$n].locked.type == "github")
    and (.nodes[$n].locked.owner == $owner)
    and (.nodes[$n].locked.repo == $repo)
    and (.nodes[$n].locked.rev != null)
    and (.nodes[$n].original.type == "github")
    and (.nodes[$n].original.owner == $owner)
    and (.nodes[$n].original.repo == $repo)
    and (.nodes[$n].original.ref == $ref)
  ' "$file" >/dev/null
}

all_inputs="$( { get_inputs "$old_lock"; get_inputs "$new_lock"; } | sort -u )"
nixpkgs_changed=0

for input in $all_inputs; do
  if ! input_changed "$input" "$old_lock" "$new_lock"; then
    continue
  fi

  if [ "$input" = "nixpkgs" ] || [ "$input" = "nixpkgs-unstable" ]; then
    if jq -e --arg n "$input" '.allowed_inputs | index($n) != null' "$policy" >/dev/null; then
      if ! validate_source "$input" "$new_lock"; then
        add_reason "$input source changed outside expected GitHub owner/repo/ref"
      fi
      if [ "$input" = "nixpkgs" ]; then
        nixpkgs_changed=1
      fi
      if [ "$input" = "nixpkgs-unstable" ]; then
        while IFS= read -r file; do
          rel="${file#"$tmp_dir/head/"}"
          if ! jq -e --arg f "$rel" '.unstable_allowed_nix_files | index($f) != null' "$policy" >/dev/null; then
            add_reason "nixpkgs-unstable is referenced outside allowed scope: $rel"
          fi
        done < <(find "$tmp_dir/head" -name '*.nix' -type f -print0 | xargs -0 -r grep -l 'nixpkgs-unstable' 2>/dev/null || true)
      fi
    else
      add_reason "input changed that is not allowed for auto-merge: $input"
    fi
  else
    add_reason "sensitive or unknown input changed: $input"
  fi
done

if [ "$nixpkgs_changed" -eq 1 ] && [ "$high" -eq 0 ]; then
  old_versions_path="$(nix build "path:$tmp_dir/base#risk-versions" --no-link --print-out-paths 2>/dev/null)"
  new_versions_path="$(nix build "path:$tmp_dir/head#risk-versions" --no-link --print-out-paths 2>/dev/null)"
  old_versions="$(jq -S . "$old_versions_path")"
  new_versions="$(jq -S . "$new_versions_path")"

  while IFS=$'\t' read -r pkg rule; do
    old_v="$(printf '%s' "$old_versions" | jq -r --arg p "$pkg" '.[$p] // empty')"
    new_v="$(printf '%s' "$new_versions" | jq -r --arg p "$pkg" '.[$p] // empty')"
    if [ -z "$old_v" ] || [ -z "$new_v" ]; then
      add_reason "important package missing from risk-versions output: $pkg"
      continue
    fi
    [ "$old_v" = "$new_v" ] && continue
    case "$rule" in
      any)
        add_reason "important package changed: $pkg $old_v -> $new_v"
        ;;
      major)
        old_major="${old_v%%.*}"
        new_major="${new_v%%.*}"
        if [ "$old_major" != "$new_major" ]; then
          add_reason "important package major changed: $pkg $old_v -> $new_v"
        fi
        ;;
      *)
        add_reason "unknown change rule for $pkg: $rule"
        ;;
    esac
  done < <(jq -r '.important_packages[] | "\(.name)\t\(.change)"' "$policy")
fi

if [ "$high" -eq 0 ]; then
  risk="low"
else
  risk="high"
fi

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "risk=$risk"
    echo "reasons<<__RISK_REASONS__"
    printf '%s\n' "${reasons[@]:-}"
    echo "__RISK_REASONS__"
  } >> "$GITHUB_OUTPUT"
fi

if [ "${#reasons[@]}" -gt 0 ]; then
  printf 'risk reason: %s\n' "${reasons[@]}" >&2
fi
echo "$risk"
