public with sharing class AgentSpan {

    public static final String BUTLER_ACTION = 'run.action';
    public static final String MCP_REQUEST = 'mcp.request';
    public static final String API_CALL = 'restApi.invoke';
    public static final String FAILED = 'STATUS_CODE_ERROR';
    private static final String ROUTER = 'agent_router';

    public String trace;
    public String operation;
    private String status;
    private String startedAt;
    private Map<String, Object> attributes = new Map<String, Object>();


    // CONSTRUCTOR

    public AgentSpan(List<Object> row) {
        trace = (String) row[0];
        operation = (String) row[1];
        status = (String) row[2];
        startedAt = (String) row[3];

        if(String.isNotBlank((String) row[4])) {
            attributes = (Map<String, Object>) JSON.deserializeUntyped((String) row[4]);
        }
    }


    // PUBLIC

    public Boolean isAgentCall() {
        Boolean result = String.isNotBlank(tool())
                            && (operation == MCP_REQUEST || (operation == BUTLER_ACTION && !attribute('gen_ai.tool.name').startsWith(ROUTER + ',')));

        return result;
    }


    public ShowAgentActivity.Call asCall(AgentSpan apiCall) {
        ShowAgentActivity.Call result = new ShowAgentActivity.Call();
        result.timeLabel = timeLabel();
        result.tool = tool();
        result.detail = '';

        if(operation == MCP_REQUEST) {
            result.agent = attribute('mcp.client.name');
            result.channel = 'MCP';
            result.isFailure = false;
            result.outcome = 'OK';

            if(apiCall != null) {
                String httpStatus = apiCall.attribute('http.response.status_code');
                result.detail = apiCall.attribute('http.request.method') + ' ' + apiCall.attribute('url.path');
                result.isFailure = httpStatus >= '400';
                result.outcome = result.isFailure ? 'Rejected (' + httpStatus + ')' : 'OK';
            }
        }
        else {
            result.agent = 'My Org Butler';
            result.channel = 'Agentforce';
            result.isFailure = (status == FAILED);
            result.outcome = result.isFailure ? 'Failed' : 'OK';
        }

        result.isOk = !result.isFailure;
        result.hasDetail = String.isNotBlank(result.detail);

        return result;
    }


    // PRIVATE

    // Note: Butler spans name the tool as "<subagent>,<action>", MCP spans carry the bare tool name
    private String tool() {
        String result = attribute('gen_ai.tool.name');

        if(operation == BUTLER_ACTION) {
            result = result.substringAfterLast(',');
        }

        return result;
    }


    private String attribute(String name) {
        String result = '';

        if(attributes.get(name) != null) {
            result = String.valueOf(attributes.get(name));
        }

        return result;
    }


    // Note: Data Cloud returns UTC timestamps with a varying number of fraction digits, so only the seconds part is parsed
    private String timeLabel() {
        String result = '';

        if(startedAt != null && startedAt.length() >= 19) {
            result = Datetime.valueOfGmt(startedAt.substring(0, 19).replace('T', ' ')).format('MMM d, HH:mm');
        }

        return result;
    }
}
