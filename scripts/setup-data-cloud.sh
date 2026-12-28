#!/bin/bash
# Data Cloud setup: waits for provisioning, sets the Tavily key (if $TAVILY_API_KEY),
# creates the MyOrgButlerLibrary Data Library, uploads + indexes the given files.
set -e
FILES=${@:-scripts/data/policy.pdf}
ADL="/services/data/v66.0/einstein/data-libraries"

# Note: The library must not be created before Data Cloud is fully provisioned —
# gate on the indexing subsystem (search-index) too, not just the library endpoint.
echo "Waiting for Data Cloud provisioning (library endpoint)..."
until sf api request rest "$ADL" | jq -e '.libraries or .dataLibraries' >/dev/null 2>&1; do
  echo "  ...retrying in 60s"; sleep 60
done
echo "Waiting for Data Cloud provisioning (search-index subsystem)..."
until sf api request rest "/services/data/v66.0/ssot/search-index" | jq -e '.semanticSearchDefinitionDetails' >/dev/null 2>&1; do
  echo "  ...retrying in 60s"; sleep 60
done
echo "Data Cloud is provisioned."

if [ -n "$TAVILY_API_KEY" ]; then
  echo "Setting Tavily API key"
  sf api request rest "/services/data/v66.0/named-credentials/credential" --method POST --header "Content-Type: application/json" \
     --body "{\"externalCredential\":\"TavilyApi\",\"principalName\":\"ApiKey\",\"principalType\":\"NamedPrincipal\",\"credentials\":{\"ApiKey\":{\"value\":\"$TAVILY_API_KEY\",\"encrypted\":true}}}"
fi

find_library() {
  sf api request rest "$ADL" | jq -r '(.dataLibraries // .libraries // [])[] | select(.developerName=="MyOrgButlerLibrary") | .libraryId' | head -n1
}

create_library() {
  # Note: --description is mandatory since CLI 2.162 ("'description' is required").
  CREATED=$(sf agent adl create --name MyOrgButlerLibrary --developer-name MyOrgButlerLibrary --description "Company documents the Butler searches with Search Data Library" --source-type sfdrive --index-mode enhanced --json) || true
  echo "$CREATED" | jq -r '.result.libraryId // empty'
}

# Prints SUCCESS or FAILED once the library's Data Lake Object stage has settled.
data_lake_stage() {
  local stage
  for _ in $(seq 1 30); do
    stage=$(sf agent adl status --library-id "$1" --json 2>/dev/null | jq -r '.result.indexingStatus.stageDetails[]? | select(.name=="DATA_LAKE_OBJECT") | .status')
    case "$stage" in
      SUCCESS|FAILED) echo "$stage"; return ;;
    esac
    sleep 10
  done
  echo "TIMEOUT"
}

# Note: For some minutes after Data Cloud is provisioned, a new library fails its Data
# Lake Object stage with ADL_DC_INSUFFICIENT_ACCESS although both gates above pass. The
# failure is final for that library and blocks every upload, so delete it and try again.
echo "Creating Data Library"
for ATTEMPT in $(seq 1 10); do
  LIB_ID=$(find_library)
  if [ -z "$LIB_ID" ]; then
    LIB_ID=$(create_library)
  fi
  if [ -z "$LIB_ID" ]; then
    echo "ERROR: Could not create the Data Library: $(echo "$CREATED" | jq -r '.message // .')"
    exit 1
  fi

  STAGE=$(data_lake_stage "$LIB_ID")
  if [ "$STAGE" = "SUCCESS" ]; then
    break
  fi

  echo "  Library $LIB_ID is not usable (Data Lake Object stage: $STAGE) — deleting it, retrying in 120s ($ATTEMPT/10)"
  sf agent adl delete --library-id "$LIB_ID" --json >/dev/null
  LIB_ID=""
  sleep 120
done
if [ -z "$LIB_ID" ]; then
  echo "ERROR: Data Cloud did not accept a Data Library after 10 attempts"
  exit 1
fi

# Note: 'adl upload' (unlike 'adl file add') also triggers indexing and waits for the retriever.
echo "Uploading files to library $LIB_ID"
FILE_FLAGS=""; for f in $FILES; do FILE_FLAGS="$FILE_FLAGS --file $f"; done
sf agent adl upload --library-id "$LIB_ID" $FILE_FLAGS --wait 30

echo "Waiting for chunks..."
TRIES=0
until sf apex run -f "$(dirname $0)/wait-for-chunks.apex" 2>&1 | grep -q 'USER_DEBUG.*READY'; do
  TRIES=$((TRIES+1))
  if [ $TRIES -ge 30 ]; then echo "FAILED: no chunks after 30 minutes"; exit 1; fi
  echo "  ...retrying in 60s"; sleep 60
done
