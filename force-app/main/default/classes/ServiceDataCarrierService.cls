/**
 * Server-side authorized carrier status lookup orchestrator.
 *
 * Accepts bounded batches (max 10) of public Order or ReturnOrder references,
 * verifies entitlement in Salesforce (`WITH USER_MODE` + Customer scope predicates),
 * resolves the carrier Lookup_Reference__c (Order.PoNumber) server-side, and queries
 * the replaceable ICarrierStatusProvider.
 */
public with sharing class ServiceDataCarrierService {

    public static final Integer MAX_BATCH = 10;

    public class CarrierItemResult {
        public String businessRef;
        public String entityType;
        public String resolvedOrderNumber;
        public String resolvedPoNumber;
        public String relatedCaseNumber;
        public String providerOutcome; // SUCCESS, NO_MATCH, UNAVAILABLE, NOT_AUTHORIZED
        public String carrierName;
        public String trackingNumber;
        public String carrierStatus;
        public String lastUpdateUtc;
        public String estimatedDeliveryDate;
        public String actualDeliveryDate;
        public String lastLocation;
        public String statusNote;
        public Boolean isSimulated;
    }

    public class CarrierBatchResult {
        public Boolean success;
        public String providerName;
        public Boolean isSimulated;
        public Boolean hasUnavailableItems;
        public String errorMessage;
        public List<CarrierItemResult> items;
    }

    public static CarrierBatchResult lookupAuthorizedBatch(
        String entityType,
        List<String> publicReferences,
        ServiceDataAuthService.AuthContext auth
    ) {
        CarrierBatchResult res = new CarrierBatchResult();
        ICarrierStatusProvider provider = CarrierStatusProviderFactory.getProvider();
        res.providerName = provider.getProviderName();
        res.isSimulated = provider.isSimulated();
        res.hasUnavailableItems = false;
        res.items = new List<CarrierItemResult>();
        res.success = false;

        if (auth == null || !auth.isAuthorized) {
            res.errorMessage = auth != null ? auth.denialReason : 'Unauthorized carrier lookup.';
            return res;
        }
        if (publicReferences == null || publicReferences.isEmpty()) {
            res.errorMessage = 'Provide at least one Order or ReturnOrder public reference.';
            return res;
        }

        List<String> boundedRefs = new List<String>();
        for (String r : publicReferences) {
            if (String.isNotBlank(r)) boundedRefs.add(r.trim());
            if (boundedRefs.size() >= MAX_BATCH) break;
        }

        String normEntity = String.isBlank(entityType) ? 'Order' : entityType.trim();
        Map<String, String> refToCarrierKey = new Map<String, String>();
        Map<String, String> refToOrderNum = new Map<String, String>();
        Map<String, String> refToCaseNum = new Map<String, String>();

        try {
            if (normEntity.equalsIgnoreCase('ReturnOrder')) {
                Map<String, Object> binds = new Map<String, Object>{ 'refs' => boundedRefs };
                List<String> wh = new List<String>{ 'ReturnOrderNumber IN :refs' };
                String ent = ServiceDataQueryEngine.buildCustomerEntitlementClause('ReturnOrder', auth, binds, 'ro');
                if (String.isNotBlank(ent)) wh.add(ent);

                String soql = 'SELECT ReturnOrderNumber, Case.CaseNumber, Order.OrderNumber, Order.PoNumber FROM ReturnOrder WHERE ' +
                    String.join(wh, ' AND ') + ' LIMIT ' + MAX_BATCH;
                for (ReturnOrder ro : (List<ReturnOrder>) Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE)) {
                    if (ro.Order != null && String.isNotBlank(ro.Order.PoNumber)) {
                        refToCarrierKey.put(ro.ReturnOrderNumber.toUpperCase(), ro.Order.PoNumber);
                        refToOrderNum.put(ro.ReturnOrderNumber.toUpperCase(), ro.Order.OrderNumber);
                    }
                    if (ro.Case != null) {
                        refToCaseNum.put(ro.ReturnOrderNumber.toUpperCase(), ro.Case.CaseNumber);
                    }
                }
            } else {
                // Support Order lookup by OrderNumber or PoNumber (after server-side entitlement check!)
                Map<String, Object> binds = new Map<String, Object>{ 'refs' => boundedRefs };
                List<String> wh = new List<String>{ '(OrderNumber IN :refs OR PoNumber IN :refs)' };
                String ent = ServiceDataQueryEngine.buildCustomerEntitlementClause('Order', auth, binds, 'ord');
                if (String.isNotBlank(ent)) wh.add(ent);

                String soql = 'SELECT Id, OrderNumber, PoNumber FROM Order WHERE ' +
                    String.join(wh, ' AND ') + ' LIMIT ' + MAX_BATCH;
                Map<Id, Order> orderById = new Map<Id, Order>();
                for (Order o : (List<Order>) Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE)) {
                    orderById.put(o.Id, o);
                    if (String.isNotBlank(o.PoNumber)) {
                        refToCarrierKey.put(o.OrderNumber.toUpperCase(), o.PoNumber);
                        refToCarrierKey.put(o.PoNumber.toUpperCase(), o.PoNumber);
                        refToOrderNum.put(o.OrderNumber.toUpperCase(), o.OrderNumber);
                        refToOrderNum.put(o.PoNumber.toUpperCase(), o.OrderNumber);
                    }
                }
            }
        } catch (Exception ex) {
            res.errorMessage = 'Unable to verify record entitlement for carrier lookup: ' + ex.getMessage();
            return res;
        }

        // Batch-query external provider ONLY for authorized references
        List<String> authorizedKeys = new List<String>(new Set<String>(refToCarrierKey.values()));
        Map<String, CarrierStatusRecord> carrierByKey = authorizedKeys.isEmpty()
            ? new Map<String, CarrierStatusRecord>()
            : provider.lookupBatch(authorizedKeys);

        for (String rawRef : boundedRefs) {
            CarrierItemResult item = new CarrierItemResult();
            item.businessRef = rawRef;
            item.entityType = normEntity;
            item.isSimulated = res.isSimulated;
            String key = refToCarrierKey.get(rawRef.toUpperCase());

            if (String.isBlank(key)) {
                // Intentionally never confirms whether another customer owns this reference
                item.providerOutcome = 'NOT_AUTHORIZED';
                item.carrierStatus = 'Not Available';
                item.statusNote = 'No authorized fulfillment reference found matching "' + rawRef + '".';
                res.items.add(item);
                continue;
            }

            item.resolvedPoNumber = key;
            item.resolvedOrderNumber = refToOrderNum.get(rawRef.toUpperCase());
            item.relatedCaseNumber = refToCaseNum.get(rawRef.toUpperCase());

            CarrierStatusRecord cr = carrierByKey.get(key.toUpperCase());
            if (cr == null) {
                item.providerOutcome = 'NO_MATCH';
                item.carrierStatus = 'Not Found';
                item.statusNote = 'Carrier returned no tracking record for ' + key + '.';
            } else {
                item.providerOutcome = cr.providerOutcome;
                item.carrierName = cr.carrierName;
                item.trackingNumber = cr.trackingNumber;
                item.carrierStatus = cr.carrierStatus;
                item.lastUpdateUtc = cr.lastUpdateUtc;
                item.estimatedDeliveryDate = cr.estimatedDeliveryDate != null ? ServiceDataQueryEngine.formatFieldValue(cr.estimatedDeliveryDate) : null;
                item.actualDeliveryDate = cr.actualDeliveryDate != null ? ServiceDataQueryEngine.formatFieldValue(cr.actualDeliveryDate) : null;
                item.lastLocation = cr.lastLocation;
                item.statusNote = cr.statusNote;
                if (cr.providerOutcome == 'UNAVAILABLE') {
                    res.hasUnavailableItems = true;
                }
            }
            res.items.add(item);
        }

        res.success = true;
        return res;
    }
}
