#!/bin/bash

: "${REPO_OWNER:?REPO_OWNER is required}"
: "${REPO_NAME:?REPO_NAME is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"

cleanup() {
  # Deregister exactly once. This runs on EXIT as well as on the signals, so a
  # runner that dies on its own -- a crash, or GitHub refusing a deprecated
  # version -- removes itself instead of lingering in the repo's runner list as
  # an offline ghost. Without it the stale entries accumulate on every restart,
  # because the runner name is derived from $HOSTNAME (the container ID), which
  # is new every time Compose recreates the container, so --replace never
  # matches the previous registration.
  [ -n "${CLEANED_UP:-}" ] && return
  CLEANED_UP=1
  # Nothing to remove if config.sh never completed. Newer runners rename
  # .runner to .runner_migrated after the broker migration, so check both.
  [ -f .runner ] || [ -f .runner_migrated ] || return

  echo "Removing runner..."
  local REMOVE_TOKEN
  REMOVE_TOKEN=$(curl -s -X POST \
    -H "Accept: application/vnd.github+json" \
    -H "Authorization: Bearer ${GH_TOKEN}" \
    "https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}/actions/runners/remove-token" \
    | jq -r '.token')
  ./config.sh remove --token "${REMOVE_TOKEN}"
}

trap cleanup EXIT SIGTERM SIGINT

# Auto-generate a fresh registration token using the GitHub PAT
RUNNER_TOKEN=$(curl -s -X POST \
  -H "Accept: application/vnd.github+json" \
  -H "Authorization: Bearer ${GH_TOKEN}" \
  "https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}/actions/runners/registration-token" \
  | jq -r '.token')

if [ -z "$RUNNER_TOKEN" ] || [ "$RUNNER_TOKEN" = "null" ]; then
  echo "ERROR: Failed to generate registration token"
  exit 1
fi

# Drop stale registration state from a previous container start. A restarted
# container keeps its filesystem, and runner >= 2.33x renames these files to
# *_migrated; leaving any of them behind makes config.sh fail with "already
# configured" and run.sh loop on "Value cannot be null (configuredSettings)".
rm -f .runner .runner_migrated \
  .credentials .credentials_migrated \
  .credentials_rsaparams

EXTRA_ARGS=()
if [ "${RUNNER_EPHEMERAL:-false}" = "true" ]; then
  EXTRA_ARGS+=(--ephemeral)
fi

./config.sh --unattended \
  --url "https://github.com/${REPO_OWNER}/${REPO_NAME}" \
  --token "${RUNNER_TOKEN}" \
  --name "${RUNNER_NAME_PREFIX:-gh-runner}-${HOSTNAME}" \
  --labels "${RUNNER_LABELS:-self-hosted,linux}" \
  --replace \
  --disableupdate \
  "${EXTRA_ARGS[@]}" || {
  # Fail loudly so Docker restarts the container, instead of starting run.sh
  # unconfigured and looking "Up" while never connecting to GitHub.
  echo "ERROR: config.sh failed"
  exit 1
}

./run.sh &
wait $!
