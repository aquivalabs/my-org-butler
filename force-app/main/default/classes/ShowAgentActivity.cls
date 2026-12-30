// Note: Agentforce requires global
@SuppressWarnings('PMD.AvoidGlobalModifier')
global with sharing class ShowAgentActivity {

    private static final Integer DEFAULT_MAX_CALLS = 10;
    private static final String BUTLER_ACTION = 'run.action';
    private static final String MCP_REQUEST = 'mcp.request';
    private static final String API_CALL = 'restApi.invoke';
    private static final String ROUTER = 'agent_router';
    private static final String FAILED = 'STATUS_CODE_ERROR';
    private static final Integer MAX_SHARES = 5;

    private static final String SPAN_FIELDS =
        'SELECT ssot__TelemetryTrace__c, ssot__OperationName__c, ssot__StatusCode__c, ' +
               'ssot__StartDateTime__c, ssot__TelemetrySpanAttributeText__c ' +
        'FROM ssot__TelemetryTraceSpan__dlm ';
    private static final String NEWEST_FIRST = 'ORDER BY ssot__StartDateTime__c DESC';


    @InvocableMethod(label='MyOrgButler: Show Agent Activity'
                     description='Show the latest tool calls of My Org Butler and of outside agents connected over MCP, read from the Data Cloud agent tracing data')
    global static List<Output> execute(List<Input> inputs) {
        Output output = new Output();

        try {
            output.activity = activity(spans(inputs[0]), inputs[0]);
        }
        catch(Exception ex) {
            output.activity = unavailable(ex.getMessage());
        }

        return new List<Output>{ output };
    }


    // PRIVATE

    private static List<Span> spans(Input input) {
        List<Span> result = new List<Span>();

        for(Object row : DataCloudSql.rows(spansQuery(input))) {
            result.add(new Span((List<Object>) row));
        }

        return result;
    }


    // Note: Butler and outside-agent spans are fetched with separate limits, so a busy butler cannot push the few outside calls out of the result
    private static String spansQuery(Input input) {
        String butlerFilter = 'WHERE ssot__OperationName__c = \'' + BUTLER_ACTION + '\' ';

        if(input.onlyFailures == true) {
            butlerFilter += 'AND ssot__StatusCode__c = \'' + FAILED + '\' ';
        }

        String result = 'SELECT * FROM (' +
            '(' + SPAN_FIELDS + butlerFilter + NEWEST_FIRST + ' LIMIT 100) ' +
            'UNION ALL ' +
            '(' + SPAN_FIELDS + 'WHERE ssot__OperationName__c IN (\'' + MCP_REQUEST + '\', \'' + API_CALL + '\') ' + NEWEST_FIRST + ' LIMIT 100)' +
            ') AS spans ' + NEWEST_FIRST;

        return result;
    }


    // Note: The listed calls stop at maxCalls, the statistics cover every call that was read
    private static Activity activity(List<Span> spans, Input input) {
        Activity result = new Activity();
        result.calls = new List<Call>();

        Map<String, Span> apiCalls = apiCallsByTrace(spans);
        Integer maxCalls = maxCalls(input);
        Statistics statistics = new Statistics();

        for(Span span : spans) {
            if(span.isAgentCall()) {
                Call call = span.asCall(apiCalls.get(span.trace));
                statistics.add(call);

                if(result.calls.size() < maxCalls && isListed(call, input)) {
                    result.calls.add(call);
                }
            }
        }

        result.hasCalls = !result.calls.isEmpty();
        result.isEmpty = result.calls.isEmpty();
        result.headline = headline(result.calls.size(), failures(result.calls));

        // Note: A failures-only read skips the successful butler calls, so its statistics would be wrong
        statistics.fill(result);
        result.hasStats = (input.onlyFailures != true && statistics.byAgent.total > 0);

        return result;
    }


    private static Integer failures(List<Call> calls) {
        Integer result = 0;

        for(Call call : calls) {
            if(call.isFailure) {
                result++;
            }
        }

        return result;
    }


    private static Boolean isListed(Call call, Input input) {
        Boolean result = (call.isFailure || input.onlyFailures != true);

        return result;
    }


    private static Integer percent(Integer part, Integer total) {
        Integer result = 0;

        if(total > 0) {
            result = Math.round(part * 100.0 / total);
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


    private static Map<String, Span> apiCallsByTrace(List<Span> spans) {
        Map<String, Span> result = new Map<String, Span>();

        for(Span span : spans) {
            if(span.operation == API_CALL) {
                result.put(span.trace, span);
            }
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

    private class Span {
        private String trace;
        private String operation;
        private String status;
        private String startedAt;
        private Map<String, Object> attributes = new Map<String, Object>();

        private Span(List<Object> row) {
            trace = (String) row[0];
            operation = (String) row[1];
            status = (String) row[2];
            startedAt = (String) row[3];

            if(String.isNotBlank((String) row[4])) {
                attributes = (Map<String, Object>) JSON.deserializeUntyped((String) row[4]);
            }
        }

        private Boolean isAgentCall() {
            Boolean result = String.isNotBlank(tool())
                                && (operation == MCP_REQUEST || (operation == BUTLER_ACTION && !attribute('gen_ai.tool.name').startsWith(ROUTER + ',')));

            return result;
        }

        private Call asCall(Span apiCall) {
            Call result = new Call();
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


    private class Statistics {
        private Tally byAgent = new Tally();
        private Tally byTool = new Tally();
        private Integer failed = 0;

        private void add(Call call) {
            byAgent.add(call.agent);
            byTool.add(call.tool);

            if(call.isFailure) {
                failed++;
            }
        }

        private void fill(Activity activity) {
            activity.agents = byAgent.top(MAX_SHARES);
            activity.tools = byTool.top(MAX_SHARES);
            activity.totalLabel = String.valueOf(byAgent.total);
            activity.failedLabel = String.valueOf(failed);
            activity.agentsLabel = String.valueOf(byAgent.counts.size());
            activity.successPercent = percent(byAgent.total - failed, byAgent.total);
            activity.successLabel = activity.successPercent + '%';
        }
    }


    private class Tally {
        private Map<String, Integer> counts = new Map<String, Integer>();
        private Integer total = 0;

        private void add(String label) {
            Integer count = counts.containsKey(label) ? counts.get(label) : 0;
            counts.put(label, count + 1);
            total++;
        }

        private List<Share> top(Integer maxShares) {
            List<Share> result = new List<Share>();
            Map<String, Integer> remaining = counts.clone();

            while(result.size() < maxShares && !remaining.isEmpty()) {
                String largest = largest(remaining);
                result.add(share(largest, remaining.remove(largest)));
            }

            return result;
        }

        private String largest(Map<String, Integer> remaining) {
            String result;

            for(String label : remaining.keySet()) {
                if(result == null || remaining.get(label) > remaining.get(result)) {
                    result = label;
                }
            }

            return result;
        }

        private Share share(String label, Integer count) {
            Share result = new Share();
            result.label = label;
            result.countLabel = count + (count == 1 ? ' call' : ' calls');
            result.percent = percent(count, total);

            return result;
        }
    }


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
