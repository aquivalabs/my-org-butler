#!/bin/bash
# Headless Toolkit prep for a third-party agent (Claude Code) working this org through
# the Salesforce Hosted MCP server: admin permission set, a read-only scope and a
# password for the OAuth login. The registration itself is manual, see
# docs/scratch-org-manual-setup.md.
source `dirname $0`/config.sh
ORG=${1:-$SCRATCH_ORG_ALIAS}
# Note: ScopedAccess only exists from API v68.0 on — the project's v66.0 answers NOT_FOUND.
API_VERSION="68.0"
TOOLING="/services/data/v$API_VERSION/tooling"
SCOPE_NAME="OrgButlerReadOnly"
READABLE_OBJECTS="Account Contact Opportunity"

tooling_query() {
  sf data query --use-tooling-api --api-version "$API_VERSION" --target-org "$ORG" --query "$1" --json 2>/dev/null
}

tooling_create() {
  sf api request rest "$TOOLING/sobjects/$1" --method POST --target-org "$ORG" \
     --header "Content-Type: application/json" --body "$2" 2>/dev/null
}

echo "Assigning Manage Headless Toolkit permission set"
# Note: A repeated assignment fails with "Duplicate PermissionSetAssignment" — fine on reruns.
sf org assign permset --name HeadlessToolkitManage --target-org "$ORG" >/dev/null 2>&1 \
  || echo "  already assigned, or the org has no Headless Toolkit"

echo "Creating scope $SCOPE_NAME"
# Note: Agent Identity registrations are managed External Client Apps, which the
# Metadata API refuses to create. Scopes are plain Tooling API records, and the
# ScopedAccess metadata type is unknown to the CLI registry (2.161), so they are
# created here instead of living in unpackaged/.
SCOPE_ID=$(tooling_query "SELECT Id FROM ScopedAccess WHERE DeveloperName='$SCOPE_NAME'" | jq -r '.result.records[0].Id // empty')
if [ -z "$SCOPE_ID" ]; then
  RESPONSE=$(tooling_create ScopedAccess "{\"DeveloperName\":\"$SCOPE_NAME\",\"MasterLabel\":\"Org Butler Read Only\",\"Description\":\"Read Accounts, Contacts and Opportunities. No create, edit or delete.\"}")
  SCOPE_ID=$(echo "$RESPONSE" | jq -r '.id? // empty' 2>/dev/null)
fi
if [ -z "$SCOPE_ID" ]; then
  echo "ERROR: Could not create scope $SCOPE_NAME: $RESPONSE"
  exit 1
fi

for OBJECT in $READABLE_OBJECTS; do
  EXISTING=$(tooling_query "SELECT COUNT() FROM ScopedAccessRule WHERE ParentId='$SCOPE_ID' AND Resource='/sobjects/$OBJECT' AND Action='Read' AND Effect='Allow'" | jq -r '.result.totalSize // empty')
  if [ -z "$EXISTING" ]; then
    echo "ERROR: Could not read the rules of scope $SCOPE_NAME"
    exit 1
  fi
  if [ "$EXISTING" = "0" ]; then
    RESPONSE=$(tooling_create ScopedAccessRule "{\"ParentId\":\"$SCOPE_ID\",\"Effect\":\"Allow\",\"Action\":\"Read\",\"Resource\":\"/sobjects/$OBJECT\"}")
    if [ "$(echo "$RESPONSE" | jq -r '.success? // false' 2>/dev/null)" != "true" ]; then
      echo "ERROR: Could not allow Read on $OBJECT: $RESPONSE"
      exit 1
    fi
  fi
  echo "  Allow Read /sobjects/$OBJECT"
done

echo "Making sure the org user has a password"
# Note: The hosted MCP server sends scratch org users to test.salesforce.com, which
# needs username + password. Scratch org users have none until one is generated.
if ! sf org auth show-user-password --target-org "$ORG" --json >/dev/null 2>&1; then
  if ! sf org generate password --target-org "$ORG" >/dev/null 2>&1; then
    echo "ERROR: Could not generate a password for the org user"
    exit 1
  fi
fi
echo "  show it with: sf org auth show-user-password --target-org $ORG"
