@JsonAccess(serializable='always' deserializable='always')
global with sharing class ShsrCheckCarrierAction {
    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Record ID or Reference' description='Authorized Case ID, CaseNumber, ReturnOrderNumber, or OrderNumber. Carrier lookup key is resolved server-side after checking access.' required=true)
        global String recordIdOrRef;

        @InvocableVariable(label='Audience' description='Employee or Customer (defaults to Employee).')
        global String audience;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Shipment Status Result' description='Structured live carrier status card rendered by c/shsrShipmentCard.')
        global ShsrShipmentStatusResult shipmentResult;
    }

    @InvocableMethod(
        label='SHSR Check External Carrier Status'
        description='Invoke the replaceable ICarrierStatusProvider server-side for an authorized Case, Order, or ReturnOrder. Distinguishes warehouse label creation from carrier pickup scan, stale data, no match, and provider outage.'
        category='Service Handoff and Shift Review'
    )
    global static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response r = new Response();
            r.shipmentResult = ShsrEvidenceService.checkCarrierForRecord(
                req != null ? req.recordIdOrRef : null,
                req != null ? req.audience : 'Employee'
            );
            out.add(r);
        }
        return out;
    }
}
