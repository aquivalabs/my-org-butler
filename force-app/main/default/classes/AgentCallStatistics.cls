public with sharing class AgentCallStatistics {

    private static final Integer MAX_SHARES = 5;

    public Integer failed = 0;

    private Tally byAgent = new Tally();
    private Tally byTool = new Tally();


    // CONSTRUCTOR

    public AgentCallStatistics(List<ShowAgentActivity.Call> calls) {
        for(ShowAgentActivity.Call call : calls) {
            byAgent.add(call.agent);
            byTool.add(call.tool);

            if(call.isFailure) {
                failed++;
            }
        }
    }


    // PUBLIC

    public void fill(ShowAgentActivity.Activity activity) {
        activity.agents = byAgent.top();
        activity.tools = byTool.top();
        activity.totalLabel = String.valueOf(byAgent.total);
        activity.failedLabel = String.valueOf(failed);
        activity.agentsLabel = String.valueOf(byAgent.counts.size());
        activity.successPercent = percent(byAgent.total - failed, byAgent.total);
        activity.successLabel = activity.successPercent + '%';
    }


    // PRIVATE

    private static Integer percent(Integer part, Integer total) {
        Integer result = 0;

        if(total > 0) {
            result = Math.round(part * 100.0 / total);
        }

        return result;
    }


    // INNER

    private class Tally {
        private Map<String, Integer> counts = new Map<String, Integer>();
        private Integer total = 0;

        private void add(String label) {
            Integer count = counts.containsKey(label) ? counts.get(label) : 0;
            counts.put(label, count + 1);
            total++;
        }

        private List<ShowAgentActivity.Share> top() {
            List<ShowAgentActivity.Share> result = ranked(counts.clone());

            return result;
        }

        private List<ShowAgentActivity.Share> ranked(Map<String, Integer> remaining) {
            List<ShowAgentActivity.Share> result = new List<ShowAgentActivity.Share>();

            while(result.size() < MAX_SHARES && !remaining.isEmpty()) {
                String label = largest(remaining);
                result.add(share(label, remaining.remove(label)));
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

        private ShowAgentActivity.Share share(String label, Integer count) {
            ShowAgentActivity.Share result = new ShowAgentActivity.Share();
            result.label = label;
            result.countLabel = count + (count == 1 ? ' call' : ' calls');
            result.percent = percent(count, total);

            return result;
        }
    }
}
