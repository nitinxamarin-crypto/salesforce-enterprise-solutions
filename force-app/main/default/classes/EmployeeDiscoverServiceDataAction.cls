/**
 * Employee-audience DiscoverServiceData invocable action.
 * Runs in the signed-in employee's Salesforce sharing & FLS context (`with sharing`).
 */
public with sharing class EmployeeDiscoverServiceDataAction {
    public class Request {
        @InvocableVariable(label='Entity API Name' description='Optional entity API name (Case, ReturnOrder, Order, Asset, Account, Contact) for field/relationship details.')
        public String entityName;

        @InvocableVariable(label='Operation Name' description='Optional external operation name (e.g., LookupCarrierStatus).')
        public String operationName;
    }

    public class Response {
        @InvocableVariable(label='Catalog JSON' description='Schema- and FLS-validated employee discovery catalog JSON.')
        public String catalogJson;
    }

    @InvocableMethod(
        label='Employee Discover Service Data'
        description='Inspect approved employee-visible Salesforce entities, fields (filtered by signed-in user FLS), relationships, and external operations.'
        category='Employee Service Data Explorer'
    )
    public static List<Response> discover(List<Request> requests) {
        List<Response> out = new List<Response>();
        if (requests == null || requests.isEmpty()) {
            Response r = new Response();
            r.catalogJson = ServiceDataCatalogService.discoverAsJson(ServiceDataAuthService.Audience.EMPLOYEE, null, null);
            out.add(r);
            return out;
        }
        for (Request req : requests) {
            Response r = new Response();
            r.catalogJson = ServiceDataCatalogService.discoverAsJson(
                ServiceDataAuthService.Audience.EMPLOYEE,
                req != null ? req.entityName : null,
                req != null ? req.operationName : null
            );
            out.add(r);
        }
        return out;
    }
}
