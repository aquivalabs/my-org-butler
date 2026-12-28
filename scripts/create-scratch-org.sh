#!/bin/bash
source `dirname $0`/config.sh

execute() {
  $@ || exit
}

# Restore from cache if we have an auth URL for this alias. The DevHub keeps the
# scratch org alive for 30 days; only the runner-local SFDX auth file is missing
# across CI runs, so re-logging in is enough to skip provisioning.
AUTH_CACHE_FILE="/tmp/sfdx-auth-${SCRATCH_ORG_ALIAS}.url"
if [ -f "$AUTH_CACHE_FILE" ] && ! grep -q '^force://' "$AUTH_CACHE_FILE"; then
  echo "Cached auth for $SCRATCH_ORG_ALIAS is not an SFDX auth URL — discarding"
  rm -f "$AUTH_CACHE_FILE"
fi
if [ -s "$AUTH_CACHE_FILE" ]; then
  echo "Found cached auth for $SCRATCH_ORG_ALIAS — attempting restore"
  if sf org login sfdx-url --alias "$SCRATCH_ORG_ALIAS" --set-default --sfdx-url-stdin < "$AUTH_CACHE_FILE" \
     && sf org display --target-org "$SCRATCH_ORG_ALIAS" >/dev/null 2>&1; then
    echo "Restored $SCRATCH_ORG_ALIAS — skipping provisioning"
    exit 0
  fi
  echo "Cached auth invalid (org expired or revoked) — falling through to fresh provisioning"
  rm -f "$AUTH_CACHE_FILE"
fi

# Portable in-place sed: BSD (macOS) needs an empty backup arg, GNU (Linux) doesn't.
sed_inplace() {
  if [ "$(uname)" = "Linux" ]; then
    sed -i "$@"
  else
    sed -i '' "$@"
  fi
}

# Note: Data Cloud provisioning installs managed packages (ssot, ~11 min) in the
# background. The org runs one deployment at a time, so anything we deploy
# meanwhile sits Pending behind that install. Salesforce has left that install
# queued for 25 minutes before starting it, hence the 60 minute limit.
wait_for_deploy_queue() {
  local busy
  for _ in $(seq 1 240); do
    busy=$(sf data query --use-tooling-api --query "SELECT COUNT() FROM DeployRequest WHERE Status IN ('Pending','InProgress')" --json 2>/dev/null | jq -r '.result.totalSize')
    case "$busy" in
      0) return 0 ;;
      ''|null) echo "  could not read the deploy queue — retrying" ;;
      *) echo "  $busy deployment(s) still queued or running in the org — waiting" ;;
    esac
    sleep 15
  done
  echo "ERROR: Deploy queue did not drain within 60 minutes"
  return 1
}

# Prints "<Id> <Status>" of the newest deployment a user (not the platform) started.
latest_user_deploy() {
  sf data query --use-tooling-api --query "SELECT Id, Status FROM DeployRequest WHERE CreatedBy.Name != 'Automated Process' ORDER BY CreatedDate DESC LIMIT 1" --json 2>/dev/null | jq -r '.result.records[0] | "\(.Id) \(.Status)"'
}

bot_versions() {
  sf data query --query "SELECT COUNT() FROM BotVersion WHERE BotDefinition.DeveloperName='$1'" --json 2>/dev/null | jq -r '.result.totalSize // 0'
}

# Note: `sf agent publish` ends with its own bundle deploy and gives up after 10
# minutes when that deploy is queued behind a background package install. The
# BotVersion exists by then and the queued deploy still completes org-side. So a
# failed publish counts as done only if it left a new deploy that succeeded and a
# new BotVersion. Never re-publish: that creates a duplicate version.
publish_agent() {
  local agent=$1
  wait_for_deploy_queue || exit 1
  local deploy_before=$(latest_user_deploy)
  local versions_before=$(bot_versions "$agent")

  if sf agent publish authoring-bundle --api-name "$agent" --skip-retrieve; then
    return
  fi

  echo "Publish of $agent did not return cleanly — waiting for its queued deploy to finish"
  wait_for_deploy_queue || exit 1
  local deploy_after=$(latest_user_deploy)
  local versions_after=$(bot_versions "$agent")

  if [ "$deploy_after" = "$deploy_before" ] || [[ "$deploy_after" != *" Succeeded" ]] || [ "$versions_after" -le "$versions_before" ]; then
    echo "ERROR: Publish of $agent failed (latest deploy: $deploy_after, bot versions: $versions_before -> $versions_after)"
    exit 1
  fi
  echo "Publish of $agent completed org-side"
}

# HEADLESS=true skips steps that require human interaction or a populated Data Library.
HEADLESS=${HEADLESS:-false}

if [ -n "$(git status --porcelain)" ]; then
  echo "ERROR: Working tree is dirty. Commit or stash your changes before running this script."
  exit 1
fi

echo "Updating tools"
# Note: 'npm install -g' reinstalls all 700 packages even when current — only run it when needed
if ! command -v sf >/dev/null || ! npm outdated --global @salesforce/cli >/dev/null; then
  npm install --global @salesforce/cli
fi
sf plugins update

if [ -z "$DEV_HUB_URL" ]; then
  echo "set default devhub user"
  execute sf config set target-dev-hub=$DEV_HUB_ALIAS

  echo "Deleting old scratch org"
  sf org delete scratch --no-prompt --target-org $SCRATCH_ORG_ALIAS
fi

NO_NAMESPACE_FLAG=""
if [ "$NAMESPACE" = "false" ]; then
  NO_NAMESPACE_FLAG="--no-namespace"
fi

echo "Creating scratch org"
execute sf org create scratch --alias $SCRATCH_ORG_ALIAS --set-default --definition-file ./config/project-scratch-def.json --duration-days 30 $NO_NAMESPACE_FLAG

echo "Make sure Org user is english with German timezone and formats"
sf data update record --sobject User --where "Name='User User'" --values "LanguageLocaleKey='en_US' TimeZoneSidKey='Europe/Berlin' LocaleSidKey='de_DE_EURO'"

echo "Enabling Prompt Builder and the Headless Toolkit"
# Note: Without HeadlessToolkitManage the ScopedAccess in unpackaged fails to deploy
# with "An unexpected error occurred".
execute sf org assign permset --name EinsteinGPTPromptTemplateManager --name AgentPlatformBuilder --name HeadlessToolkitManage

if [ "$NAMESPACE" = "false" ]; then
  echo "Deploying base package shims (no-namespace mode)"
  execute sf project deploy start --source-dir no-namespace --concise

  echo "Stripping namespace from source"
  sed_inplace 's/aquiva_os__//g; s/aquiva_os\.//g; s/"namespace": "aquiva_os"/"namespace": ""/' sfdx-project.json
  find force-app unpackaged scripts -type f \( -name "*.cls" -o -name "*.xml" -o -name "*.yaml" \) -exec sed -i.bak 's/aquiva_os__//g; s/aquiva_os\.//g' {} + && find force-app unpackaged scripts -name "*.bak" -delete

  # Note: Restore source even if deploy fails — namespace stripping rewrites files in place
  trap 'echo "Restoring namespace in source"; git checkout -- sfdx-project.json force-app/ unpackaged/ scripts/' EXIT
else
  echo "Installing dependencies"
  execute sf package install --package "app-foundations@LATEST" --publish-wait 3 --wait 10
fi

echo "Pushing changes to scratch org"
execute sf project deploy start --source-dir force-app --concise --ignore-conflicts

# Note: bundle first, then publish + activate, then the rest of unpackaged —
# the AgentAccess permset and the AiTestingDefinitions need the published agent.
echo "Deploying Agent Script bundle"
execute sf project deploy start --source-dir unpackaged/main/default/aiAuthoringBundles --concise --ignore-conflicts

echo "Publishing My Org Butler from Agent Script bundle"
publish_agent MyOrgButler

echo "Activate My Org Butler"
execute bash `dirname $0`/activate-agent.sh MyOrgButler

echo "Pushing unpackaged changes to scratch org"
execute sf project deploy start --source-dir unpackaged --concise --ignore-conflicts

if [ "$NAMESPACE" = "false" ]; then
  echo "Restoring namespace in source"
  git checkout -- sfdx-project.json force-app/ unpackaged/ scripts/
  trap - EXIT
fi

echo "Assigning permissions"
execute sf org assign permset --name MyOrgButlerUser --name AgentAccess

echo "Creating Sample Data"
sf apex run --file scripts/create-sample-data.apex

echo "Uploading Proposal to Acme Opportunity"
OPP_ID=$(sf data query --query "SELECT Id FROM Opportunity WHERE Name='Acme Q1 Expansion Deal' LIMIT 1" --json | jq -r '.result.records[0].Id')
sf data create file --file "scripts/data/proposal.pdf" --title "Acme Q1 Expansion Proposal" --parent-id "$OPP_ID"

echo "Running Apex Tests"
sf apex run test --test-level RunLocalTests --wait 30 --code-coverage --result-format human

echo "Caching auth URL for reuse across CI runs"
# Note: `sf org display --verbose` redacts sfdxAuthUrl (seen on CLI 2.161) — only
# `sf org auth show-sfdx-auth-url` still returns it.
AUTH_URL=$(sf org auth show-sfdx-auth-url --target-org "$SCRATCH_ORG_ALIAS" --json 2>/dev/null | jq -r '.result.sfdxAuthUrl // empty')
case "$AUTH_URL" in
  force://*) echo "$AUTH_URL" > "$AUTH_CACHE_FILE" ;;
  *) echo "WARNING: No SFDX auth URL available — not caching"; rm -f "$AUTH_CACHE_FILE" ;;
esac

if [ "$HEADLESS" != "true" ]; then
  echo ""
  echo "=================== MANUAL SETUP ==================="
  echo " 1. Setup > Audit > Einstein Generative AI: enable Agent Analytics + Session Tracing"
  echo " 2. Skipped Tavily key? Set it on External Credential > TavilyApi"
  echo " 3-6. Third-party agent (Claude Code): activate the MCP server, register the agent"
  echo " Step numbers and details: docs/scratch-org-manual-setup.md"
  echo "===================================================="
  sf org open
  read -p "Press Enter when done (or to skip)..."

  echo "Setting up Data Cloud (library, files, index)"
  execute bash `dirname $0`/setup-data-cloud.sh scripts/data/policy.pdf

  echo "Running AgentRegression suite (Agentforce Studio runner)"
  mkdir -p /tmp/ae && rm -f /tmp/ae/*.json
  sf agent test run --api-name AgentRegression --wait 30 --result-format json > /tmp/ae/AgentRegression_run1.json 2>&1
fi
