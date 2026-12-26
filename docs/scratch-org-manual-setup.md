# Scratch org: manual setup steps

`./scripts/create-scratch-org.sh` builds the org. The steps below are left for you: most
have no API, so do them in the browser after the script opens the org.

Run the script with a clean working tree. It rewrites source files to strip the
namespace and restores them with `git checkout`, so it refuses to start when
`git status` shows changes.

The script caches the org login in `/tmp/sfdx-auth-<alias>.url`. While that file exists
and the org is alive, a rerun logs in to the existing org and stops. Delete the file to
get a fresh org.

| # | Step | Needed for |
|---|------|------------|
| 1 | Turn on Agent Analytics and Session Tracing | Agent test runs, session traces |
| 2 | Set the Tavily API key | Web search action |
| 3 | Activate the hosted MCP server | Third-party agent |
| 4 | Turn on Agent Observability | Tracing the third-party agent |
| 5 | Register the third-party agent | Third-party agent |
| 6 | Connect Claude Code | Third-party agent |

Steps 1 and 2 belong to the pause in the script ("Press Enter when done"). Steps 3 to 6
can be done any time afterwards.

## 1. Agent Analytics and Session Tracing

Setup → **Einstein Audit, Analytics, and Monitoring Setup**. Turn on **Agent Analytics**
and **Agentforce Session Tracing**.

## 2. Tavily API key

Skip this if you exported `TAVILY_API_KEY` before running the script. The script sets
the key for you in that case.

1. Get a key at [tavily.com](https://tavily.com/).
2. Setup → **Named Credentials** → `TavilyApi` → open the linked External Credential
   `TavilyApi`.
3. Create a Named Principal with parameter name `ApiKey` and the key as value.

## Third-party agent: Claude Code as a second front door

The repo shows the same org served by two agents: My Org Butler inside Salesforce
(Agentforce), and Claude Code outside it. Claude Code connects through the Salesforce
Hosted MCP server and is registered in the Headless Toolkit App, which gives it its own
identity, a scope that limits what it can touch, and a trace of what it did.

The script already did this part (`scripts/setup-third-party-agent.sh`):

- assigned the **Manage Headless Toolkit** permission set to the org user
- created the scope **Org Butler Read Only**: read Accounts, Contacts and
  Opportunities, nothing else
- generated a password for the org user

Registration itself cannot be scripted. A registered agent is a managed External Client
App, and the Metadata API rejects it with "A managed external client app can't be
created or updated from the metadata API".

### 3. Activate the hosted MCP server

Setup → **MCP Servers** (under API Catalog) → **Salesforce Servers** tab → turn on
`sobject-all`.

If the Salesforce Servers tab is missing, the org lacks `MCPService_Permission`. Only
Salesforce Support can enable it.

### 4. Agent Observability (optional)

Setup → **Agent Observability (Beta)** → turn on tracing spans. Data collection can take
up to 30 minutes to start. Without this the agent works, but the Headless Toolkit App
shows no activity for it.

### 5. Register the agent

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

Copy the consumer key from the agent's detail page. There is no client secret: a local
agent uses PKCE.

### 6. Connect Claude Code

Add the server. Scratch orgs and sandboxes use the `sandbox` path:

    claude mcp add --transport http org-butler \
      https://api.salesforce.com/platform/mcp/v1/sandbox/platform/sobject-all \
      --client-id <consumer key> --callback-port 8080

Start Claude Code, run `/mcp`, pick `org-butler` and authenticate. The login page is
`test.salesforce.com`. Username and password:

    sf org display user --target-org my-org-butler_DEV
    sf org auth show-user-password --target-org my-org-butler_DEV

### Check that the scope works

1. Ask Claude Code: "What is the amount of the Acme Q1 Expansion Deal?" It should answer
   from the org.
2. Ask it to delete that opportunity. The scope should stop the delete, although the
   org user is allowed to delete opportunities.

With step 4 done, both calls appear in the Headless Toolkit App under **Observe**.

### Troubleshooting

| Symptom | Cause |
|---------|-------|
| `Invalid token` from the MCP endpoint | The token did not come from the registered agent. A normal CLI session token is rejected. |
| `redirect_uri_mismatch` at login | The Redirect URL in the registration is not `http://localhost:8080/callback`, or `--callback-port` is not 8080. |
| No scope named `Org Butler Read Only` | Run `./scripts/setup-third-party-agent.sh`. It is safe to rerun. |
| "You can't add the MCP OAuth scope to this external client app" | You created a plain External Client App. Only apps registered through Agent Identity can use the MCP scope. |

## References

- [Quickstart: Register and Scope Your Third-Party Agent](https://help.salesforce.com/s/articleView?id=platform.headless_toolkit_app_register_third_party_agents.htm&type=5)
- [Prepare Your Org for the Headless Toolkit App](https://help.salesforce.com/s/articleView?id=platform.headless_toolkit_app_org_prep.htm&type=5)
- [Create a Scope](https://help.salesforce.com/s/articleView?id=platform.headless_toolkit_app_create_a_scope.htm&type=5)
- [Salesforce Hosted MCP Servers](https://developer.salesforce.com/docs/platform/hosted-mcp-servers/guide/hosted-mcp-servers-overview.html)
