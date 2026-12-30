@IsTest
private class DataCloudSql_Test {


    @IsTest
    private static void query() {

        // Setup
        DataCloudSql.mockedResponse = '{"data":[["a"]]}';


        // Exercise
        String actual = DataCloudSql.query('SELECT 1');


        // Verify
        Assert.areEqual('{"data":[["a"]]}', actual);
    }


    @IsTest
    private static void rows() {

        // Setup
        DataCloudSql.mockedResponse = '{"data":[["a", 1],["b", 2]]}';


        // Exercise
        List<Object> actual = DataCloudSql.rows('SELECT 1');


        // Verify
        Assert.areEqual(2, actual.size());
        Assert.areEqual('b', ((List<Object>) actual[1])[0]);
    }


    @IsTest
    private static void rowsWithoutData() {

        // Setup
        DataCloudSql.mockedResponse = '{"data":null}';


        // Exercise
        List<Object> actual = DataCloudSql.rows('SELECT 1');


        // Verify
        Assert.areEqual(0, actual.size());
    }


    @IsTest
    private static void unescaped() {

        // Exercise
        List<Object> actual = DataCloudSql.unescaped(new List<Object>{ '{&quot;a&quot;:1}', 2 });


        // Verify
        Assert.areEqual('{"a":1}', actual[0]);
        Assert.areEqual(2, actual[1]);
    }
}
