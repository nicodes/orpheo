#!/usr/bin/env bash
# Fail when immutable releases are on for this repository or enforced by its owner (owner policy: releases stay
# mutable). GH_TOKEN must be able to read the repository's Administration settings; when it is empty, warn that the
# check was left to the runbook.
set -euo pipefail
if [[ -z "${GH_TOKEN:-}" ]]; then
    echo "::warning title=Immutable releases not checked::Without a RELEASE_SETTINGS_TOKEN secret the workflow cannot read the setting; the runbook checks it before tagging."
    exit 0
fi
settings=$(gh api "repos/$GITHUB_REPOSITORY/immutable-releases")
echo "Immutable releases: $settings"
jq -e '.enabled == false and .enforced_by_owner == false' <<< "$settings" > /dev/null \
    || { echo "::error::Immutable releases are on for $GITHUB_REPOSITORY or enforced by its owner; turn them off first."; exit 1; }
