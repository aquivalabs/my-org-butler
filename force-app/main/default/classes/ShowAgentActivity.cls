// Note: Agentforce requires global
@SuppressWarnings('PMD.AvoidGlobalModifier')
global with sharing class ShowAgentActivity {

    private static final Integer DEFAULT_MAX_CALLS = 10;

    private static final String SPAN_FIELDS =
        'SELECT ssot__TelemetryTrace__c, ssot__OperationName__c, ssot__StatusCode__c, ' +
               'ssot__StartDateTime__c, ssot__TelemetrySpanAttributeText__c ' +
        'FROM ssot__TelemetryTraceSpan__dlm ';
    private static final String NEWEST_FIRST = 'ORDER BY ssot__StartDateTime__c DESC';


    @InvocableMethod(label='MyOrgButler: Show Agent Activity'
                     description='Show the latest tool calls of My Org Butler and of outside agents connected over MCP, read from the Data Cloud agent tracing data')
    global static List<Output> execute(List<Input> inputs) {
        List<Output> result = new List<Output>{ new Output() };

        try {
            result[0].activity = activity(calls(spans(inputs[0])), inputs[0]);
        }
        catch(Exception ex) {
            result[0].activity = unavailable(ex.getMessage());
        }

        return result;
    }


    // PRIVATE

    private static List<AgentSpan> spans(Input input) {
        List<AgentSpan> result = new List<AgentSpan>();

        for(Object row : DataCloudSql.rows(spansQuery(input))) {
            result.add(new AgentSpan((List<Object>) row));
        }

        return result;
    }


    // Note: Butler and outside-agent spans are fetched with separate limits, so a busy butler cannot push the few outside calls out of the result
    private static String spansQuery(Input input) {
        String result = 'SELECT * FROM (' +
            '(' + SPAN_FIELDS + butlerFilter(input) + NEWEST_FIRST + ' LIMIT 100) ' +
            'UNION ALL ' +
            '(' + SPAN_FIELDS + 'WHERE ssot__OperationName__c IN (\'' + AgentSpan.MCP_REQUEST + '\', \'' + AgentSpan.API_CALL + '\') ' + NEWEST_FIRST + ' LIMIT 100)' +
            ') AS spans ' + NEWEST_FIRST;

        return result;
    }


    private static String butlerFilter(Input input) {
        String result = 'WHERE ssot__OperationName__c = \'' + AgentSpan.BUTLER_ACTION + '\' ';

        if(input.onlyFailures == true) {
            result += 'AND ssot__StatusCode__c = \'' + AgentSpan.FAILED + '\' ';
        }

        return result;
    }


    private static List<Call> calls(List<AgentSpan> spans) {
        List<Call> result = calls(spans, apiCallsByTrace(spans));

        return result;
    }


    private static List<Call> calls(List<AgentSpan> spans, Map<String, AgentSpan> apiCalls) {
        List<Call> result = new List<Call>();

        for(AgentSpan span : spans) {
            if(span.isAgentCall()) {
                result.add(span.asCall(apiCalls.get(span.trace)));
            }
        }

        return result;
    }


    private static Map<String, AgentSpan> apiCallsByTrace(List<AgentSpan> spans) {
        Map<String, AgentSpan> result = new Map<String, AgentSpan>();

        for(AgentSpan span : spans) {
            if(span.operation == AgentSpan.API_CALL) {
                result.put(span.trace, span);
            }
        }

        return result;
    }


    // Note: The listed calls stop at maxCalls, the statistics cover every call that was read. A failures-only read skips the successful butler calls, so its statistics would be wrong
    private static Activity activity(List<Call> calls, Input input) {
        Activity result = new Activity();
        result.calls = listed(calls, input);
        result.hasCalls = !result.calls.isEmpty();
        result.isEmpty = result.calls.isEmpty();
        result.headline = headline(result.calls.size(), new AgentCallStatistics(result.calls).failed);

        new AgentCallStatistics(calls).fill(result);
        result.hasStats = (input.onlyFailures != true && !calls.isEmpty());

        return result;
    }


    private static List<Call> listed(List<Call> calls, Input input) {
        List<Call> result = new List<Call>();

        for(Call call : calls) {
            if(result.size() < maxCalls(input) && (call.isFailure || input.onlyFailures != true)) {
                result.add(call);
            }
        }

        return result;
    }


    private static Integer maxCalls(Input input) {
        Integer result = DEFAULT_MAX_CALLS;

        if(input.maxCalls != null && input.maxCalls > 0) {
            result = input.maxCalls;
        }

        return result;
    }


    private static String headline(Integer calls, Integer failures) {
        String result = 'No agent calls found in the tracing data';

        if(calls > 0) {
            result = calls + ' recent agent calls, ' + failures + ' failed or rejected';
        }

        return result;
    }


    private static Activity unavailable(String reason) {
        Activity result = new Activity();
        result.calls = new List<Call>();
        result.agents = new List<Share>();
        result.tools = new List<Share>();
        result.hasCalls = false;
        result.isEmpty = true;
        result.hasStats = false;
        result.headline = 'Agent tracing data is not available: ' + reason;

        return result;
    }


    // INNER

    global class Input {
        @InvocableVariable(label='Max Calls' description='How many calls to show. Defaults to 10.')
        global Integer maxCalls;

        @InvocableVariable(label='Only Failures' description='True to show only failed or rejected calls.')
        global Boolean onlyFailures;

        // Note: Empty constructor required for Invocable Methods deserialization
        @SuppressWarnings('PMD.EmptyStatementBlock')
        global Input() {}
    }


    global class Output {
        @InvocableVariable(label='Activity' description='Recent agent calls with a headline, shaped for the agentActivity widget')
        global Activity activity;
    }


    global class Activity {
        @AuraEnabled
        @InvocableVariable(label='Headline' description='Summary line, for example 10 recent agent calls, 2 failed or rejected')
        global String headline;

        @AuraEnabled
        @InvocableVariable(label='Has Calls' description='True when at least one call is listed')
        global Boolean hasCalls;

        @AuraEnabled
        @InvocableVariable(label='Is Empty' description='True when no call is listed')
        global Boolean isEmpty;

        @AuraEnabled
        @InvocableVariable(label='Calls' description='The listed calls, newest first')
        global List<Call> calls;

        @AuraEnabled
        @InvocableVariable(label='Has Stats' description='True when the statistics are filled')
        global Boolean hasStats;

        @AuraEnabled
        @InvocableVariable(label='Success Percent' description='Share of successful calls among all calls that were read, 0 to 100')
        global Integer successPercent;

        @AuraEnabled
        @InvocableVariable(label='Success Label' description='Success percent as text, for example 88%')
        global String successLabel;

        @AuraEnabled
        @InvocableVariable(label='Total Label' description='Number of calls that were read')
        global String totalLabel;

        @AuraEnabled
        @InvocableVariable(label='Failed Label' description='Number of failed or rejected calls among them')
        global String failedLabel;

        @AuraEnabled
        @InvocableVariable(label='Agents Label' description='Number of different agents among them')
        global String agentsLabel;

        @AuraEnabled
        @InvocableVariable(label='Agents' description='Calls per agent, largest first')
        global List<Share> agents;

        @AuraEnabled
        @InvocableVariable(label='Tools' description='Calls per tool, largest first')
        global List<Share> tools;
    }


    global class Share {
        @AuraEnabled
        @InvocableVariable(label='Label' description='Name of the agent or tool')
        global String label;

        @AuraEnabled
        @InvocableVariable(label='Count Label' description='Number of calls as text, for example 12 calls')
        global String countLabel;

        @AuraEnabled
        @InvocableVariable(label='Percent' description='Share of all calls, 0 to 100')
        global Integer percent;
    }


    global class Call {
        @AuraEnabled
        @InvocableVariable(label='Time Label' description='When the call started, in the user time zone')
        global String timeLabel;

        @AuraEnabled
        @InvocableVariable(label='Agent' description='My Org Butler or the name of the MCP client')
        global String agent;

        @AuraEnabled
        @InvocableVariable(label='Channel' description='Agentforce or MCP')
        global String channel;

        @AuraEnabled
        @InvocableVariable(label='Tool' description='Name of the action or MCP tool that was called')
        global String tool;

        @AuraEnabled
        @InvocableVariable(label='Detail' description='HTTP method and path of the API call an MCP tool made')
        global String detail;

        @AuraEnabled
        @InvocableVariable(label='Has Detail' description='True when detail is filled')
        global Boolean hasDetail;

        @AuraEnabled
        @InvocableVariable(label='Outcome' description='OK, Failed or Rejected with the HTTP status')
        global String outcome;

        @AuraEnabled
        @InvocableVariable(label='Is Ok' description='True when the call succeeded')
        global Boolean isOk;

        @AuraEnabled
        @InvocableVariable(label='Is Failure' description='True when the call failed or was rejected')
        global Boolean isFailure;
    }
}
