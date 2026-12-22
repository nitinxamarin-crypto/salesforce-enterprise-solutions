@IsTest
private class CaseStatusLookupTest {

    @TestSetup
    static void setup() {
        insert new Case(Subject = 'Replacement card not arrived', Status = 'Working', Priority = 'High');
    }

    @IsTest
    static void returnsStatusForExistingCase() {
        Case c = [SELECT CaseNumber FROM Case LIMIT 1];

        CaseStatusLookup.Request req = new CaseStatusLookup.Request();
        req.caseNumber = c.CaseNumber;

        Test.startTest();
        List<CaseStatusLookup.Response> res = CaseStatusLookup.lookup(new List<CaseStatusLookup.Request>{ req });
        Test.stopTest();

        System.assertEquals(1, res.size());
        System.assertEquals(true, res[0].found);
        System.assertEquals('Working', res[0].status);
        System.assertEquals('High', res[0].priority);
        System.assert(res[0].message.contains('Working'), 'Message should state the status');
    }

    @IsTest
    static void matchesWhenLeadingZerosAreDropped() {
        Case c = [SELECT CaseNumber FROM Case LIMIT 1];
        // Customers often type the number without leading zeros.
        String typed = String.valueOf(Integer.valueOf(c.CaseNumber));

        CaseStatusLookup.Request req = new CaseStatusLookup.Request();
        req.caseNumber = typed;

        List<CaseStatusLookup.Response> res = CaseStatusLookup.lookup(new List<CaseStatusLookup.Request>{ req });

        System.assertEquals(true, res[0].found, 'Typed number "' + typed + '" should match ' + c.CaseNumber);
    }

    @IsTest
    static void returnsFriendlyMessageForUnknownCase() {
        CaseStatusLookup.Request req = new CaseStatusLookup.Request();
        req.caseNumber = '99999999';

        List<CaseStatusLookup.Response> res = CaseStatusLookup.lookup(new List<CaseStatusLookup.Request>{ req });

        System.assertEquals(false, res[0].found);
        System.assertEquals(null, res[0].status);
        System.assert(res[0].message.contains('could not find'));
    }

    @IsTest
    static void handlesBulkRequestsInOneCall() {
        Case c = [SELECT CaseNumber FROM Case LIMIT 1];

        CaseStatusLookup.Request good = new CaseStatusLookup.Request();
        good.caseNumber = c.CaseNumber;
        CaseStatusLookup.Request missing = new CaseStatusLookup.Request();
        missing.caseNumber = '12345678';
        CaseStatusLookup.Request blank = new CaseStatusLookup.Request();

        List<CaseStatusLookup.Response> res = CaseStatusLookup.lookup(
            new List<CaseStatusLookup.Request>{ good, missing, blank }
        );

        System.assertEquals(3, res.size());
        System.assertEquals(true, res[0].found);
        System.assertEquals(false, res[1].found);
        System.assertEquals(false, res[2].found);
    }
}
