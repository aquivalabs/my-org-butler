# My Org Butler — Agent Script

The agent is migrated from classic Agentforce metadata to **Agent Script**; work happens
on `main`. This file describes the current state and plan — nothing else. Coding
standards live in `.claude/rules/`.

## Architecture (current)

- **The agent** is `unpackaged/main/default/aiAuthoringBundles/MyOrgButler/MyOrgButler.agent`
  (AiAuthoringBundle). One subagent (`butler`), 19 actions: 16 Apex (`apex://<Class>`),
  1 prompt template (`generatePromptResponse://AnswerFromFile`), 2 standard actions
  (`EmployeeCopilot__IdentifyRecordByName`, `EmployeeCopilot__GetRecordDetails`).
  Router (`agent_router`) transitions unconditionally to the butler via `after_reasoning`;
  the butler runs on Claude Sonnet 4.6 (`model_config`), the org default model is
  AWS-hosted Anthropic (Setup → Einstein Audit, Analytics, and Monitoring Setup).
  Butler reasoning carries anti-fabrication rules (never claim success without a
  successful action call, explicit tool mentions MUST call the tool, schema answers
  only from ExploreOrgSchema).
- **Classic agent metadata** is deleted from the working tree (also the classic Bot/
  GenAiPlannerBundle copies that lived in `unpackaged/` — they broke fresh-org deploys
  once the plugins were gone). Git tag `pre-agent-script-migration` marks the last
  commit with the full classic implementation.
- Deploy → publish → activate: deploying the bundle only stores source in the org.
  `sf agent publish authoring-bundle --api-name MyOrgButler --skip-retrieve` compiles it
  into Bot/BotVersion/GenAiPlannerBundle; activation makes it runnable.
  `scripts/create-scratch-org.sh` does all of this.
- **Packaging**: AiAuthoringBundle and AiTestingDefinition are NOT 2GP-packageable
  (confirmed against the 2GP Agentforce packaging doc). The package ships the `.agent`
  and the test XMLs as plain-text static resources — admins open
  `<org-url>/resource/AgentScript` in the browser, copy, paste into Agent Studio.
  Deliberately no installer and no LWC viewer: for an open-source unlocked package,
  copy and paste is enough. Namespace: the packaged copy needs `apex://aquiva_os__…`
  targets (and `aquiva_os__AnswerFromFile`); `scripts/sync-agent-static-resource.sh`
  injects the `aquiva_os__` prefix when it regenerates the static resources, and
  `create-package-version.sh` runs it before building. (The scratch-org flow does the
  opposite — strips the namespace in create-scratch-org.sh.)

- **HXL widget** (Headless Experience Layer, beta): `ShowAgentActivity` reads the agent
  tracing DMO `ssot__TelemetryTraceSpan__dlm` and returns display-ready rows — butler
  `run.action` spans plus outside-agent `mcp.request` spans, whose outcome comes from the
  `restApi.invoke` span of the same trace (the MCP span itself always reports 200). The
  card is `force-app/main/default/uiWidgets/agentActivity`; the Lightning type
  `lightningTypes/agentActivity` binds `ShowAgentActivity$Activity` to it, and the action
  output in the `.agent` points at the type (`complex_data_type_name: "c__agentActivity"`,
  `is_displayable: True`). Widgets cannot compute: Apex returns every label and flag. The card uses stat tiles, `tile/progress` bars as the per-agent and per-tool charts, `tile/accordion` sections, and one bordered `tile/container` per call; HXL has no chart component (the org's palette: `POST /actions/standard/discoverUiComponents` with `{"inputs":[{"pageType":"FRAGMENT"}]}`, schemas via `getUiComponentSchemas`). A `tile/table` was tried and dropped: the Agentforce panel fits three columns and shows them as stacked cards, a fourth column pushes the card past the panel edge. A circular `tile/progress` rendered with a gray square behind it. A deployed widget `schema.json` refuses to lose an attribute ("Schema update contains breaking changes"); deploy the widget once without `schema.json`, then again with it.
  Deploy order: class → widget → Lightning type → bundle. The card renders in the
  Agentforce panel. For outside MCP clients the custom MCP server
  `unpackaged/main/default/mcpServerDefinitions/OrgButlerActivity` exposes the action as
  the tool `showAgentActivity`; its `uiResource` points at the Lightning type
  `agentActivityResult` (tagged `mcp`), which unwraps the MCP envelope
  (`outputValues.activity.…`) for the same widget. The server is switched on in Setup →
  MCP Servers (no API for it). The card renders in Claude. Apex called as an MCP tool
  has no session id (`Page.sessionId` throws `UnsupportedMockSessionOperationException`),
  so `DataCloudSql` queries through `ConnectApi.CdpQuery.querySql`, which returns text
  HTML-escaped. Not yet checked: the `c__` prefix in the namespaced package.

## Remaining phases

1. **Deterministic refactor** (next): replace prompt hacks with language constructs —

   | Classic hack | Agent Script construct |
   |---|---|
   | "LoadCustomInstructions MUST be FIRST action" | `run @actions.LoadCustomInstructions` + `set @variables.custom_instructions` before reasoning |
   | Planner attributeMappings | `set @variables.… = @outputs.…` on load AND store |
   | "ALWAYS ExploreOrgSchema/ExploreDataCloud FIRST" | `available when @variables.…_explored == True` gates |
   | "NOT for: …" negative routing in descriptions | subagent split (`data`, `data_cloud`, `org_dev`, `files_web`, `memory`, `automation`) + router |
   | Headless "NEVER create another plan" rules | dedicated `automation` subagent, visible only after transition |

   Memory store/load are now stable: `StoreCustomInstruction` is gated on a flag only a
   successful store sets (no more fake "Noted"), and the load is tested against a known
   email + a seeded Memory__c (see Learnings).
2. **README** showcase: "one agent, two implementations".

## Testing

Test definitions live in `unpackaged/main/default/aiTestingDefinitions/`. All on the
**Agentforce Studio test runner**
(Beta — the legacy AiEvaluationDefinition flow is officially "legacy" and was deleted here):

- `AgentRegression.aiTestingDefinition-meta.xml` — 15
  per-action cases. Run: `sf agent test run --api-name AgentRegression --wait 30`.
  Every expected action sequence starts with `LoadCustomInstructions`: the router runs
  it deterministically at the start of every session and the Agentforce Studio runner does not skip it.
  `action_sequence_match` is strict — stray planner action calls fail it.
- `PromptRegression.aiTestingDefinition-meta.xml` —
  prompt-template smoke tests (ConsolidateMemory via conversationHistory, AnswerFromFile).

Agentforce Studio test format facts: testCases have `inputs:` (utterance + optional contextVariables /
conversationHistory — **every** history turn needs a `topic`, even user turns) and
`scorers:` (topic_sequence_match, action_sequence_match, agent_handoff_match,
bot_response_rating, response_match, coherence, conciseness, factuality, completeness,
task_resolution, output_latency_milliseconds). Label/description max 80 chars.
The CLI returns actual/expected pairs but **no pass/fail verdicts** — grade yourself or
in the Studio UI. YAML specs are transient: `sf agent generate test-spec
--from-definition <xml>` ⇄ `sf agent test create --spec <yaml> --test-runner
agentforce-studio`. Repo keeps only the XML.

Smoke-test channel:

    POST /services/data/v66.0/actions/custom/generateAiAgentResponse/MyOrgButler
    {"inputs":[{"userMessage":"...", "sessionId":"<from previous response>"}]}

## Platform gotchas (expensive to learn — don't re-learn)

1. **Zero-input actions break the runtime.** Compiles + publishes fine, then every session
   throws `InvalidPlannerConfigException`. Fix: dummy optional input (`ignored: string`).
2. **`sf agent publish` finds bundles only in the DEFAULT package directory** (validate
   searches all) — hence `unpackaged` (where the bundle lives) is `"default": true`.
3. **`sf agent preview --api-name` can't start Employee-agent sessions**
   ([forcedotcom/cli#3608](https://github.com/forcedotcom/cli/issues/3608)); use
   `--authoring-bundle` or the REST endpoint above.
4. **`versionTag` in bundle-meta.xml is dead metadata** — publish never reads it; Builder
   version labels are the Builder's own counter. We removed it.
5. **Published bot versions are undeletable via API** (locked by AiAuthoringBundleDefVer);
   the Studio UI can delete them. Don't delete versions while a test run is in flight.
6. Version activation without the interactive picker:
   `POST /connect/bot-versions/<Id>/activation` body `{"status":"Active"}`.
7. **`sf agent adl file add` uploads but never triggers indexing** — kick
   `POST /einstein/data-libraries/<libId>/indexing` with
   `{"uploadedFiles":[{"filePath":"$agentforce_data_library$/<libId>/<file>","fileSize":<bytes>}]}`
   or files sit unindexed forever. `create-scratch-org.sh` does this automatically.
8. **Data Cloud entity names are org-specific** (`ADL_<random>_…_chunk__dlm`) — never
   hardcode them in tests or code; the agent discovers them via ExploreDataCloud.
9. AiTestingDefinition records with run history can't be deleted via API — Studio UI only.
10. **Headless Toolkit agent registrations are UI-only.** A registered third-party agent
    is a managed External Client App (`AiAgent_<name>`); the Metadata API refuses to
    create it, and a plain External Client App is refused the `MCP` OAuth scope. Scopes
    (`ScopedAccess`) are normal metadata in `unpackaged/main/default/scopedAccesses`. The
    type needs API v68.0 (hence `sourceApiVersion`) and is missing from the CLI registry
    (2.162), hence `registryCustomizations` in `sfdx-project.json` — drop that entry once
    the CLI knows the type. Manual part: `docs/scratch-org-manual-setup.md`.
11. **`sf org display` redacts `accessToken` and `sfdxAuthUrl`** (CLI 2.161). Use
    `sf org auth show-access-token` / `show-sfdx-auth-url`.
12. **Search index keys: join hits to chunks on `RecordId__c`.** In indexes built after
    the 2026-07-22 pipeline switch, the index row's `RecordId__c` is the chunk id and
    `SourceRecordId__c` is the file path (`<libId>/<file>`). `DataLibrary.cls` joins
    `h.RecordId__c = c.RecordId__c`. The key layout of older indexes is unknown.

## Deploying

Never `sf project deploy start --source-dir force-app` against a namespaced target without
the namespace strip. The scratch org is namespaceless; `create-scratch-org.sh` strips
`aquiva_os__` before deploying and restores afterwards. For single files:

    sed -i 's/aquiva_os__//g' <file> && \
      sf project deploy start --source-dir <file> --concise; \
      git checkout -- <file>

## Learnings (test stabilization, 2026-07-24)

- **Verify the ACTIVE published version before diagnosing behavior.** deploy → `sf agent
  publish` → activate is three steps and drifts easily: a deploy can report *Succeeded*
  while the active BotVersion is still an older one. Symptoms you chase may be from a
  version that isn't your source. Confirm by retrieving `AiAuthoringBundle:MyOrgButler`
  and diffing, or check the active version's content — before concluding anything. When
  versions get tangled, the clean reset is: delete the whole agent in the Studio UI, then
  redeploy fresh.
- **Deploy order after deleting the agent:** bundle → publish (creates BotVersion) →
  activate → THEN the `aiTestingDefinitions`. Deploying test defs first fails with
  "BotVersion not found" (they require an existing version). `rollbackOnError` rolls back
  the bundle too, so deploy the bundle on its own first.
- **Builder Live Test and the Agentforce Studio test runner can show different action traces** (e.g. an
  extra `LoadCustomInstructions` under test). Do NOT explain the difference until you have
  confirmed both are the same active version — most "runner artifact" theories here were
  actually a stale active version.
- **Never probe with `sf agent test run` without `--wait`.** It starts a real run; the
  runner allows one at a time, so a stray probe leaves a phantom in-progress run that
  blocks the next `--wait` run ("a test run is already in progress").
- **Redeploying an AiTestingDefinition that has run history can make it unrunnable**
  ("Test definition not found" on run although `sf agent test list` still shows it). Fix:
  delete it in the Studio UI, then redeploy.
- **Not a syntax authority:** treat `agent-script-recipes` and any Builder sidebar-AI /
  supporter explanation as unverified — they confidently fabricate constructs
  (`@session` scope, "framework preflight", `context.user.id`). The VS Code Agent Script
  language server (first-party) is the better signal; it flags real issues (e.g. `id`
  type is deprecated → use `string`).
- **Test design that stays honest:** keep the utterance natural (don't name the action);
  assert against known values. PDF/file case → ask for a fact that lives ONLY in the PDF
  (forces `AnswerWithCurrentFile`, not `GetRecordDetails` alone). PlantUML → ask for
  standard Salesforce objects and let the action description permit drawing from model
  knowledge (no `ExploreOrgSchema`). Memory-load → ask for the user email + the seeded
  Memory__c and assert `[LoadCustomInstructions]`.
- **Running user's Id for an Employee agent** comes from Apex `UserInfo.getUserId()` (already
  in the `LoadCustomInstructions` output). `$Context.EndUserId` is a Messaging/Service-agent
  variable (maps to MessagingSession) — not reliable here.

## Open items

- [ ] Phase 1 (deterministic refactor) → Phase 2 (README)
- [ ] Bug reports against forcedotcom/cli: zero-input action config passes
      validate+publish but breaks runtime; `adl file add` never triggers indexing
- [ ] **Data Library chunking broken since 2026-07-22**: files upload and every
      pipeline stage reports SUCCESS/READY/"Indexed", but chunk DMOs stay at 0 rows —
      CLI, REST and manual Studio UI creation all affected. Salesforce switched the
      index pipeline org-side that day (new indexes get GPT-4o
      `pre_process_infographics_using_llm` + `e5_large_v2`; older ones had no
      preprocessing + `multilingual-e5-large`). Suspect the LLM preprocessing step
      fails silently for PDFs in scratch orgs. Untested workaround: upload `.txt`
      (bypasses preprocessing). Diagnose with `sf agent adl status --include-artifacts`
      and `/services/data/v66.0/ssot/search-index`.
      Did not reproduce on 2026-12-25: a fresh scratch org indexed `policy.pdf` into 7
      chunks within about three minutes. One run only — close this after a second.
