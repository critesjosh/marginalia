#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

# Verify lifecycle setup, not an environment repaired by this smoke check.
node -e "if (Number(process.versions.node.split('.')[0]) !== 24) throw new Error('Expected Node 24')"
gh --version
test "$(git config --get core.hooksPath)" = ".githooks"
test -x .githooks/pre-commit

# The checks workflow runs quality, docs, bundle and cross-browser gates; this
# confirms the container can test, build and drive a browser.
npm run check
npm run build:cloudflare

# Playwright launches Vite, renders a seeded book, reopens it, and checks
# the unconfigured relay. Its fixtures block hosted service requests.
npm run test:qa -- --project=chromium --project=mobile
printf '%s\n' "Devcontainer setup, validation, build, and reader smoke checks passed."
