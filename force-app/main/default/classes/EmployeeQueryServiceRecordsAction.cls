/**
 * Employee-audience QueryServiceRecords invocable action.
 * Evaluates all queries in the signed-in employee's sharing, CRUD, and FLS context (`WITH USER_MODE`).
 */
public with sharing class EmployeeQueryServiceRecordsAction {
    public class Request {
        @InvocableVariable(label='Structured Query Plan JSON' description='Validated JSON plan with entity, fields, filters, sortBy, sortDirection, limit, and optional relatedLookups.' required=true)
        public String queryPlanJson;
    }

    public class Response {
        @InvocableVariable(label='Query Result JSON' description='Employee-accessible query result JSON with restrictedFields listed when FLS blocks a column.')
        public String resultJson;
    }

    @InvocableMethod(
        label='Employee Query Service Records'
        description='Execute a validated structured query plan in the signed-in employee sharing and FLS context. Never accepts raw SOQL.'
        category='Employee Service Data Explorer'
    )
    public static List<Response> query(List<Request> requests) {
        List<Response> out = new List<Response>();
        if (requests == null) return out;
        ServiceDataAuthService.AuthContext auth = ServiceDataAuthService.resolveEmployee();
        for (Request req : requests) {
            Response r = new Response();
            ServiceDataQueryEngine.QueryOutcome outcome =
                ServiceDataQueryEngine.executePlanJson(req != null ? req.queryPlanJson : null, auth);
            r.resultJson = JSON.serialize(outcome);
            out.add(r);
        }
        return out;
    }
}
