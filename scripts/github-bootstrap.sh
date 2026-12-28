#!/usr/bin/env bash
set -euo pipefail

if ! command -v gh >/dev/null 2>&1; then
  echo "gh CLI is required" >&2
  exit 1
fi

repo="${REPO:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}"
owner="${repo%%/*}"
name="${repo#*/}"

echo "Configuring repository: $repo"

gh api -X PATCH "repos/$repo" \
  -f allow_auto_merge=true \
  -f allow_squash_merge=true \
  -f allow_rebase_merge=false \
  -f allow_merge_commit=false \
  -F delete_branch_on_merge=true >/dev/null

create_label() {
  local name="$1" color="$2" description="$3"
  gh label create "$name" --color "$color" --description "$description" --force >/dev/null
}

create_label "auto-update" "0e8a16" "Automated flake.lock update"
create_label "risk:low" "c5def5" "Low-risk change eligible for auto-merge"
create_label "risk:high" "d93f0b" "High-risk change requiring reviewed label"
create_label "build-failed" "b60205" "Verification build failed"
create_label "reviewed" "fbca04" "Human review approved for high-risk change"
create_label "update-failure" "f9d0c4" "Scheduled update workflow failed"

payload="$(jq -n --arg owner "$owner" --arg name "$name" '
{
  name: "master-protection",
  target: "branch",
  enforcement: "active",
  conditions: {
    ref_name: {
      include: ["refs/heads/master"],
      exclude: []
    }
  },
  rules: [
    { type: "deletion" },
    { type: "non_fast_forward" },
    { type: "required_linear_history" },
    { type: "required_signatures" },
    {
      type: "pull_request",
      parameters: {
        dismiss_stale_reviews_on_push: true,
        require_code_owner_review: false,
        require_last_push_approval: false,
        required_approving_review_count: 0,
        required_review_thread_resolution: true,
        allowed_merge_methods: ["squash"]
      }
    },
    {
      type: "required_status_checks",
      parameters: {
        strict_required_status_checks_policy: false,
        required_status_checks: [
          { context: "verify" },
          { context: "risk-gate" }
        ]
      }
    }
  ],
  bypass_actors: []
}')"

existing="$(gh api "repos/$repo/rulesets" --jq '.[] | select(.name == "master-protection") | .id' | head -n 1 || true)"
if [ -n "$existing" ]; then
  printf '%s' "$payload" | gh api -X PUT "repos/$repo/rulesets/$existing" --input - >/dev/null
  echo "Updated ruleset master-protection ($existing)"
else
  printf '%s' "$payload" | gh api -X POST "repos/$repo/rulesets" --input - >/dev/null
  echo "Created ruleset master-protection"
fi

cat <<'EOM'

Repository labels and ruleset are configured.

Manual steps still required:
1. Create/install the GitHub App with Contents R/W, Pull requests R/W, Issues R/W.
2. Add repository Actions secrets APP_CLIENT_ID and APP_PRIVATE_KEY.
3. Run the update-flake workflow with workflow_dispatch and verify the PR flow.
4. Before making the repository public, scan for plaintext secrets and history.
EOM
