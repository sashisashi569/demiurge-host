#!/usr/bin/env bash
set -euo pipefail

timeout_seconds="${1:-300}"

if sudo -n true 2>/dev/null; then
  echo "sudo: already authenticated"
  exit 0
fi

cat >&2 <<'EOF'
sudo authentication required.
Run the following in another terminal:

    sudo -v

Waiting for authentication...
EOF

deadline=$((SECONDS + timeout_seconds))
while [ "$SECONDS" -lt "$deadline" ]; do
  if sudo -n true 2>/dev/null; then
    echo "sudo: authenticated"
    exit 0
  fi
  sleep 5
done

echo "sudo: authentication timed out" >&2
exit 1
