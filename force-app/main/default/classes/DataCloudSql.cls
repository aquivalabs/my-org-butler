public with sharing class DataCloudSql {

    @TestVisible
    private static String mockedResponse;


    // PUBLIC

    public static String query(String sql) {
        String result = mockedResponse;

        if(!Test.isRunningTest() || mockedResponse == null) {
            result = JSON.serialize(new Map<String, Object>{ 'data' => rows(sql) });
        }

        return result;
    }


    // Note: Queries through ConnectApi and not through a REST callout, because a callout needs a session id and Apex called as an MCP tool has none
    public static List<Object> rows(String sql) {
        List<Object> result = new List<Object>();

        if(Test.isRunningTest() && mockedResponse != null) {
            result = mockedRows();
        }
        else {
            ConnectApi.QuerySqlInput input = new ConnectApi.QuerySqlInput();
            input.sql = sql;

            try {
                for(ConnectApi.QuerySqlRow dataRow : ConnectApi.CdpQuery.querySql(input).dataRows) {
                    result.add(unescaped(dataRow.row));
                }
            }
            catch(ConnectApi.ConnectApiException ex) {
                throw new DataCloudException('Data Cloud query error: ' + ex.getMessage());
            }
        }

        return result;
    }


    // PRIVATE

    private static List<Object> mockedRows() {
        List<Object> result = (List<Object>) ((Map<String, Object>) JSON.deserializeUntyped(mockedResponse)).get('data');

        return (result == null) ? new List<Object>() : result;
    }


    // Note: ConnectApi returns text HTML-escaped (&quot; for a quote), the REST response did not
    @TestVisible
    private static List<Object> unescaped(List<Object> row) {
        List<Object> result = new List<Object>();

        for(Object value : row) {
            result.add((value instanceof String) ? ((String) value).unescapeHtml4() : value);
        }

        return result;
    }


    // INNER

    public class DataCloudException extends Exception {}
}
