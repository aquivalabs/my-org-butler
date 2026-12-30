@IsTest
private class ShowAgentActivity_Test {


    @IsTest
    private static void execute() {

        // Setup
        setup();


        // Exercise
        ShowAgentActivity.Activity actual = ShowAgentActivity.execute(new List<ShowAgentActivity.Input>{ new ShowAgentActivity.Input() })[0].activity;


        // Verify
        Assert.areEqual('3 recent agent calls, 2 failed or rejected', actual.headline);
        Assert.areEqual('deleteSobjectRecord', actual.calls[0].tool);
        Assert.areEqual('claude-code', actual.calls[0].agent);
        Assert.areEqual('Rejected (400)', actual.calls[0].outcome);
        Assert.areEqual('DELETE /latest/sobjects/Opportunity/006000000000001', actual.calls[0].detail);
    }


    @IsTest
    private static void executeSkipsRouterActions() {

        // Setup
        setup();


        // Exercise
        ShowAgentActivity.Activity actual = ShowAgentActivity.execute(new List<ShowAgentActivity.Input>{ new ShowAgentActivity.Input() })[0].activity;


        // Verify
        Assert.areEqual('SearchWeb', actual.calls[1].tool);
        Assert.areEqual('Failed', actual.calls[1].outcome);
        Assert.areEqual('QueryDataCloud', actual.calls[2].tool);
        Assert.areEqual('OK', actual.calls[2].outcome);
    }


    @IsTest
    private static void executeWithStats() {

        // Setup
        setup();


        // Exercise
        ShowAgentActivity.Activity actual = ShowAgentActivity.execute(new List<ShowAgentActivity.Input>{ new ShowAgentActivity.Input() })[0].activity;


        // Verify
        Assert.isTrue(actual.hasStats);
        Assert.areEqual(33, actual.successPercent);
        Assert.areEqual('My Org Butler', actual.agents[0].label);
        Assert.areEqual('2 calls', actual.agents[0].countLabel);
        Assert.areEqual(67, actual.agents[0].percent);
        Assert.areEqual(3, actual.tools.size());
        Assert.areEqual('2', actual.failedLabel);
    }


    @IsTest
    private static void executeOnlyFailures() {

        // Setup
        setup();

        ShowAgentActivity.Input input = new ShowAgentActivity.Input();
        input.onlyFailures = true;


        // Exercise
        ShowAgentActivity.Activity actual = ShowAgentActivity.execute(new List<ShowAgentActivity.Input>{ input })[0].activity;


        // Verify
        Assert.areEqual(2, actual.calls.size());
        Assert.isFalse(actual.hasStats);
    }


    @IsTest
    private static void executeWithMaxCalls() {

        // Setup
        setup();

        ShowAgentActivity.Input input = new ShowAgentActivity.Input();
        input.maxCalls = 1;


        // Exercise
        ShowAgentActivity.Activity actual = ShowAgentActivity.execute(new List<ShowAgentActivity.Input>{ input })[0].activity;


        // Verify
        Assert.areEqual(1, actual.calls.size());
    }


    @IsTest
    private static void executeWithoutData() {

        // Setup
        DataCloudSql.mockedResponse = '{"metadata":[],"data":null}';


        // Exercise
        ShowAgentActivity.Activity actual = ShowAgentActivity.execute(new List<ShowAgentActivity.Input>{ new ShowAgentActivity.Input() })[0].activity;


        // Verify
        Assert.isTrue(actual.isEmpty);
        Assert.isFalse(actual.hasCalls);
    }


    @IsTest
    private static void executeWithBrokenResponse() {

        // Setup
        DataCloudSql.mockedResponse = 'not json';


        // Exercise
        ShowAgentActivity.Activity actual = ShowAgentActivity.execute(new List<ShowAgentActivity.Input>{ new ShowAgentActivity.Input() })[0].activity;


        // Verify
        Assert.isTrue(actual.headline.startsWith('Agent tracing data is not available'));
    }


    // HELPER

    private static void setup() {
        List<Object> rows = new List<Object>{
            span('t1', 'restApi.invoke', '2026-12-25T04:14:17.322+00:00', new Map<String, Object>{
                'http.request.method' => 'DELETE',
                'url.path' => '/latest/sobjects/Opportunity/006000000000001',
                'http.response.status_code' => '400'
            }),
            span('t1', 'mcp.request', '2026-12-25T04:14:17.2+00:00', new Map<String, Object>{
                'gen_ai.tool.name' => 'deleteSobjectRecord',
                'mcp.client.name' => 'claude-code'
            }),
            failed(span('t2', 'run.action', '2026-12-25T04:10:00.1+00:00', new Map<String, Object>{
                'gen_ai.tool.name' => 'butler,SearchWeb'
            })),
            span('t3', 'run.action', '2026-12-25T04:09:00+00:00', new Map<String, Object>{
                'gen_ai.tool.name' => 'butler,QueryDataCloud'
            }),
            span('t3', 'run.action', '2026-12-25T04:08:00+00:00', new Map<String, Object>{
                'gen_ai.tool.name' => 'agent_router,LoadCustomInstructions'
            }),
            span('t4', 'run.action', '2026-12-25T04:07:00+00:00', new Map<String, Object>{
                'gen_ai.tool.name' => 'butler,'
            })
        };

        DataCloudSql.mockedResponse = JSON.serialize(new Map<String, Object>{ 'data' => rows });
    }


    private static List<Object> span(String trace, String operation, String startedAt, Map<String, Object> attributes) {
        List<Object> result = new List<Object>{ trace, operation, 'STATUS_CODE_UNSET', startedAt, JSON.serialize(attributes) };

        return result;
    }


    private static List<Object> failed(List<Object> span) {
        List<Object> result = span.clone();
        result[2] = 'STATUS_CODE_ERROR';

        return result;
    }
}
