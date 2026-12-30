# Scratch org: manual setup steps

`./scripts/create-scratch-org.sh` builds the org. Seven steps are left for you.

| # | Step | Needed for | When |
|---|------|------------|------|
| 1 | Turn on Agent Analytics and Session Tracing | Agent test runs, session traces | At the script's pause |
| 2 | Set the Tavily API key | Web search action | At the script's pause |
| 3 | Activate the hosted MCP server | Third-party agent | Any time after |
| 4 | Turn on Agent Observability (optional) | Tracing the third-party agent | Any time after |
| 5 | Register the third-party agent | Third-party agent | Any time after |
| 6 | Connect Claude Code | Third-party agent | Any time after |
| 7 | Show the agent activity card in Claude Desktop (optional) | HXL card outside Salesforce | Any time after |

## Before you run the script

- **Commit or stash your changes.** The script strips the namespace from source files
  and restores them with `git checkout`, so it refuses to start on a dirty tree.
- **Delete `/tmp/sfdx-auth-<alias>.url` if you want a fresh org.** While that file exists
  and the org is alive, the script logs in to the existing org and stops.

## 1. Agent Analytics and Session Tracing

Setup → **Einstein Audit, Analytics, and Monitoring Setup**. Turn on **Agent Analytics**
and **Agentforce Session Tracing**.

## 2. Tavily API key

Skip this if you exported `TAVILY_API_KEY` before running the script.

1. Get a key at [tavily.com](https://tavily.com/).
2. Setup → **Named Credentials** → `TavilyApi` → open the External Credential
   `TavilyApi`.
3. Create a Named Principal with parameter name `ApiKey` and the key as value.

## Third-party agent (steps 3 to 6)

Claude Code works the same org as My Org Butler, from outside Salesforce. It connects
through the Salesforce Hosted MCP server and is registered in the Headless Toolkit App,
which gives it an identity, a scope and a trace.

The script has already:

- assigned the **Manage Headless Toolkit** permission set to the org user
- deployed the scope **Org Butler Read Only** (read Accounts, Contacts and
  Opportunities) from `unpackaged/main/default/scopedAccesses`

## 3. Activate the hosted MCP server

Setup → **MCP Servers** → **Salesforce Servers** tab → turn on `sobject-all`.

## 4. Agent Observability (optional)

Setup → **Agent Observability (Beta)** → turn on tracing spans. Data can take up to 30
minutes to appear. Without this step the agent works, but the Headless Toolkit App shows
no activity for it.

## 5. Register the agent

App Launcher → **Headless Toolkit App** → **Secure** → **Agent Identity** →
**Register an Agent**.

| Field | Value |
|-------|-------|
| Agent name | `Org Butler (Claude Code)` |
| Managed By | Current User |
| Where the agent runs | On each user's local machine |
| How users sign in | With Salesforce (OAuth) |
| Redirect URL | `http://localhost:8080/callback` |
| Permission set | `AgentAccess` |
| Scope | `Org Butler Read Only` |

Copy the consumer key from the agent's detail page. There is no client secret.

## 6. Connect Claude Code

Add the server. Scratch orgs and sandboxes use the `sandbox` path:

    claude mcp add --transport http org-butler \
      https://api.salesforce.com/platform/mcp/v1/sandbox/platform/sobject-all \
      --client-id <consumer key> --callback-port 8080

Start Claude Code, run `/mcp`, pick `org-butler` and authenticate at
`test.salesforce.com`. Scratch org users have no password until you generate one. This
prints the username and the new password:

    sf org generate password --target-org my-org-butler_DEV

## Check that the scope works

1. Ask Claude Code: "What is the amount of the Acme Q1 Expansion Deal?" It answers from
   the org.
2. Ask it to delete that opportunity. The scope refuses the delete, although the org
   user is allowed to delete opportunities.

With step 4 done, both calls appear in the Headless Toolkit App under **Observe** →
**Agent Tracing**.

## 7. Agent activity card in Claude Desktop (optional)

The card that My Org Butler shows for "what did the agents do recently?" also renders in
Claude Desktop. The script has already deployed the custom MCP server `OrgButlerActivity`
(`unpackaged/main/default/mcpServerDefinitions`). Its one tool, `showAgentActivity`, calls
the Apex action `ShowAgentActivity` and points at the Lightning type `agentActivityResult`,
which draws the result with the `agentActivity` widget.

Claude Code calls the same tool but prints the result as text. Only clients that support
MCP Apps draw the card.

1. Setup → **MCP Servers** → turn on `Org Butler Activity`.
2. Register a second agent as in step 5, with these differences:

   | Field | Value |
   |-------|-------|
   | Agent name | `Org Butler (Claude Desktop)` |
   | Redirect URL | `https://claude.ai/api/mcp/auth_callback` |

   Not yet checked: whether the scope `Org Butler Read Only` lets the tool through. It
   only allows reads on three objects. If the call is refused, register the agent
   without that scope.
3. In Claude Desktop: **Customize** → **Connectors** → **Add custom connector**.

   | Field | Value |
   |-------|-------|
   | Server URL | `https://api.salesforce.com/platform/mcp/v1/sandbox/custom/OrgButlerActivity` |
   | OAuth Client ID | the consumer key of the new agent |
   | OAuth Client Secret | leave empty |

   On a Team or Enterprise plan only an owner can add a custom connector. A personal
   Claude account works for a scratch org.

4. Ask Claude: "What did the agents do in this org recently?"

If Claude still shows an old card after you change the widget or the Lightning type,
remove the connector and add it again.

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| `Invalid token` from the MCP endpoint | Authenticate through the registered agent. A CLI session token is rejected. |
| `redirect_uri_mismatch` at login | Set the Redirect URL to `http://localhost:8080/callback` and `--callback-port` to 8080. |
| No scope named `Org Butler Read Only` | `sf project deploy start --source-dir unpackaged/main/default/scopedAccesses` |
| "You can't add the MCP OAuth scope to this external client app" | Register the agent through Agent Identity. A plain External Client App cannot use the MCP scope. |

## References

- [Quickstart: Register and Scope Your Third-Party Agent](https://help.salesforce.com/s/articleView?id=platform.headless_toolkit_app_register_third_party_agents.htm&type=5)
- [Prepare Your Org for the Headless Toolkit App](https://help.salesforce.com/s/articleView?id=platform.headless_toolkit_app_org_prep.htm&type=5)
- [Create a Scope](https://help.salesforce.com/s/articleView?id=platform.headless_toolkit_app_create_a_scope.htm&type=5)
- [Salesforce Hosted MCP Servers](https://developer.salesforce.com/docs/platform/hosted-mcp-servers/guide/hosted-mcp-servers-overview.html)
