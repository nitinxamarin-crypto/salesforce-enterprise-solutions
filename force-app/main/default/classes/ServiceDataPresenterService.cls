/**
 * Server-side Presentation Builder for the Custom Lightning Type (`c__serviceExplorerResult`).
 *
 * CRITICAL GROUNDING RULE:
 * The LLM passes ONLY the primary entity type, an ordered list of authorized public references
 * (e.g., ["00001032", "00001033"]), the requested display field names, an optional boolean
 * `includeCarrierStatus`, and an optional short heading.
 * This service re-queries Salesforce (`WITH USER_MODE` + entitlement checks) and, if requested,
 * calls ServiceDataCarrierService server-side so the model can NEVER fabricate dates, statuses,
 * tracking numbers, or record facts in the rendered LWC card.
 */
public with sharing class ServiceDataPresenterService {

    public static ServiceExplorerDisplayResult buildDisplayResult(
        String entityType,
        List<String> publicRefs,
        List<String> requestedFields,
        Boolean includeCarrierStatus,
        Boolean includeTimeline,
        String heading,
        String clarificationPrompt,
        List<String> clarificationOptions,
        ServiceDataAuthService.AuthContext auth
    ) {
        ServiceExplorerDisplayResult result = new ServiceExplorerDisplayResult();
        result.audienceLabel = (auth != null && auth.audience == ServiceDataAuthService.Audience.EMPLOYEE) ? 'Employee' : 'Customer';
        result.heading = String.isNotBlank(heading) ? heading.abbreviate(120) : 'Service Data Explorer';

        if (auth == null || !auth.isAuthorized) {
            result.outcomeType = 'UNAUTHORIZED';
            result.summary = auth != null && String.isNotBlank(auth.denialReason)
                ? auth.denialReason
                : 'Please verify your identity before viewing personal service records.';
            result.textFallback = result.summary;
            return result;
        }

        // Clarification outcome (when user question is ambiguous, e.g. "Did it go through?")
        if (String.isNotBlank(clarificationPrompt)) {
            result.outcomeType = 'CLARIFICATION';
            result.clarificationPrompt = clarificationPrompt;
            if (clarificationOptions != null) {
                for (String opt : clarificationOptions) {
                    if (String.isNotBlank(opt)) result.clarificationOptions.add(opt.trim().abbreviate(120));
                }
            }
            result.summary = clarificationPrompt;
            result.textFallback = clarificationPrompt + (result.clarificationOptions.isEmpty() ? '' : '\nOptions: ' + String.join(result.clarificationOptions, ' | '));
            return result;
        }

        ServiceDataCatalogService.ApprovedEntity ent = ServiceDataCatalogService.getApprovedEntity(entityType, auth.audience);
        if (ent == null || publicRefs == null || publicRefs.isEmpty()) {
            result.outcomeType = 'EMPTY';
            result.summary = 'No matching authorized records were found.';
            result.textFallback = result.summary;
            return result;
        }

        // Clean & bound public refs preserving display order
        List<String> orderedRefs = new List<String>();
        Set<String> refSet = new Set<String>();
        for (String r : publicRefs) {
            if (String.isNotBlank(r) && !refSet.contains(r.trim())) {
                orderedRefs.add(r.trim());
                refSet.add(r.trim());
            }
            if (orderedRefs.size() >= 10) break;
        }

        Map<String, ServiceDataCatalogService.ApprovedField> approvedFields =
            ServiceDataCatalogService.getApprovedFields(ent.apiName, auth.audience);

        // Select approved fields + key fields for cards & timelines
        Set<String> selectCols = new Set<String>{ 'Id', ent.publicRefField };
        List<String> factFields = new List<String>();
        if (requestedFields != null) {
            for (String rf : requestedFields) {
                if (String.isBlank(rf)) continue;
                ServiceDataCatalogService.ApprovedField af = approvedFields.get(rf.trim().toLowerCase());
                if (af != null) {
                    selectCols.add(af.apiName);
                    if (!factFields.contains(af.apiName) && af.apiName != ent.publicRefField) {
                        factFields.add(af.apiName);
                    }
                }
            }
        }
        // Ensure standard title/status/date columns are present when accessible
        for (String stdCol : new List<String>{ 'Subject', 'Status', 'IsClosed', 'Priority', 'CreatedDate', 'ClosedDate', 'ExpectedArrivalDate', 'PoNumber', 'EffectiveDate', 'Name', 'SerialNumber', 'PurchaseDate', 'UsageEndDate', 'Description' }) {
            if (approvedFields.containsKey(stdCol.toLowerCase())) {
                selectCols.add(approvedFields.get(stdCol.toLowerCase()).apiName);
            }
        }
        if (ent.apiName == 'Case' && auth.audience == ServiceDataAuthService.Audience.EMPLOYEE) {
            if (ent.sobjectDescribe.fields.getMap().get('AccountId').getDescribe().isAccessible()) {
                selectCols.add('Account.Name');
            }
            if (ent.sobjectDescribe.fields.getMap().get('ContactId').getDescribe().isAccessible()) {
                selectCols.add('Contact.Name');
            }
        }

        Map<String, Object> binds = new Map<String, Object>{ 'refs' => orderedRefs };
        List<String> wh = new List<String>{ ent.publicRefField + ' IN :refs' };
        String entClause = ServiceDataQueryEngine.buildCustomerEntitlementClause(ent.apiName, auth, binds, 'pres');
        if (String.isNotBlank(entClause)) wh.add(entClause);

        String soql = 'SELECT ' + String.join(new List<String>(selectCols), ', ') +
            ' FROM ' + ent.apiName +
            ' WHERE ' + String.join(wh, ' AND ') + ' LIMIT 15';

        Map<String, SObject> byPublicRef = new Map<String, SObject>();
        Map<Id, SObject> byId = new Map<Id, SObject>();
        for (SObject rec : Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE)) {
            String pr = String.valueOf(rec.get(ent.publicRefField));
            byPublicRef.put(pr.toUpperCase(), rec);
            byId.put(rec.Id, rec);
        }

        if (byPublicRef.isEmpty()) {
            result.outcomeType = 'EMPTY';
            result.summary = 'No matching authorized records were found.';
            result.textFallback = result.summary;
            return result;
        }

        // If carrier status is requested, resolve linked ReturnOrder/Order server-side with entitlement checks!
        Map<Id, ReturnOrder> caseIdToRo = new Map<Id, ReturnOrder>();
        Map<String, ServiceDataCarrierService.CarrierItemResult> carrierByBusinessRef = new Map<String, ServiceDataCarrierService.CarrierItemResult>();
        Boolean anyCarrierUnavailable = false;
        Boolean anyCarrierFound = false;

        if (includeCarrierStatus == true) {
            List<String> carrierLookupRefs = new List<String>();
            String carrierEntity = 'Order';
            if (ent.apiName == 'Case') {
                Map<String, Object> roBinds = new Map<String, Object>{ 'cIds' => byId.keySet() };
                List<String> roWh = new List<String>{ 'CaseId IN :cIds' };
                String roEnt = ServiceDataQueryEngine.buildCustomerEntitlementClause('ReturnOrder', auth, roBinds, 'pro');
                if (String.isNotBlank(roEnt)) roWh.add(roEnt);
                for (ReturnOrder ro : (List<ReturnOrder>) Database.queryWithBinds(
                    'SELECT Id, ReturnOrderNumber, Status, ExpectedArrivalDate, CreatedDate, CaseId, Order.OrderNumber, Order.PoNumber FROM ReturnOrder WHERE ' +
                    String.join(roWh, ' AND ') + ' ORDER BY CreatedDate DESC',
                    roBinds, AccessLevel.USER_MODE
                )) {
                    if (!caseIdToRo.containsKey(ro.CaseId)) {
                        caseIdToRo.put(ro.CaseId, ro);
                        carrierLookupRefs.add(ro.ReturnOrderNumber);
                    }
                }
                carrierEntity = 'ReturnOrder';
            } else if (ent.apiName == 'ReturnOrder') {
                carrierEntity = 'ReturnOrder';
                carrierLookupRefs.addAll(orderedRefs);
            } else if (ent.apiName == 'Order') {
                carrierEntity = 'Order';
                carrierLookupRefs.addAll(orderedRefs);
            }

            if (!carrierLookupRefs.isEmpty()) {
                ServiceDataCarrierService.CarrierBatchResult batch =
                    ServiceDataCarrierService.lookupAuthorizedBatch(carrierEntity, carrierLookupRefs, auth);
                if (batch.success) {
                    for (ServiceDataCarrierService.CarrierItemResult ci : batch.items) {
                        carrierByBusinessRef.put(ci.businessRef.toUpperCase(), ci);
                        if (ci.providerOutcome == 'UNAVAILABLE') anyCarrierUnavailable = true;
                        if (ci.providerOutcome == 'SUCCESS' || ci.providerOutcome == 'NO_MATCH' || ci.providerOutcome == 'UNAVAILABLE') {
                            anyCarrierFound = true;
                        }
                    }
                }
            }
        }

        // Build ordered display items (1..N)
        Integer pos = 1;
        List<String> fallbackLines = new List<String>();
        for (String ref : orderedRefs) {
            SObject rec = byPublicRef.get(ref.toUpperCase());
            if (rec == null) continue;

            ServiceExplorerDisplayItem item = new ServiceExplorerDisplayItem();
            item.position = pos;
            item.entityType = ent.label;
            item.publicRef = String.valueOf(rec.get(ent.publicRefField));
            item.title = deriveTitle(ent.apiName, rec, item.publicRef);
            item.crmStatus = deriveStatus(ent.apiName, rec);
            item.crmStatusVariant = deriveVariant(item.crmStatus);

            if (ent.apiName == 'Case' && auth.audience == ServiceDataAuthService.Audience.EMPLOYEE) {
                SObject acctObj = rec.getSObject('Account');
                SObject contObj = rec.getSObject('Contact');
                if (acctObj != null) {
                    item.secondaryRef = String.valueOf(acctObj.get('Name')) + (contObj != null ? ' · ' + String.valueOf(contObj.get('Name')) : '');
                }
            }

            // Populate requested facts only (keeping cards uncluttered)
            List<String> colsToShow = factFields.isEmpty() ? defaultFactColumns(ent.apiName, approvedFields) : factFields;
            for (String col : colsToShow) {
                ServiceDataCatalogService.ApprovedField af = approvedFields.get(col.toLowerCase());
                if (af == null) continue;
                Object val = rec.get(af.apiName);
                if (val != null) {
                    item.facts.add(new ServiceExplorerFieldFact(af.label, ServiceDataQueryEngine.formatFieldValue(val), 'Salesforce'));
                }
            }

            // Attach linked ReturnOrder + live Carrier details if requested
            ServiceDataCarrierService.CarrierItemResult ci = null;
            ReturnOrder linkedRo = (ent.apiName == 'Case') ? caseIdToRo.get(rec.Id) : null;
            if (linkedRo != null) {
                item.secondaryRef = String.isNotBlank(item.secondaryRef)
                    ? item.secondaryRef + ' · Replacement ' + linkedRo.ReturnOrderNumber
                    : 'Replacement ' + linkedRo.ReturnOrderNumber + (linkedRo.Order != null && String.isNotBlank(linkedRo.Order.PoNumber) ? ' (' + linkedRo.Order.PoNumber + ')' : '');
                ci = carrierByBusinessRef.get(linkedRo.ReturnOrderNumber.toUpperCase());
            } else if (includeCarrierStatus == true) {
                ci = carrierByBusinessRef.get(item.publicRef.toUpperCase());
            }

            if (ci != null) {
                item.hasCarrierInfo = true;
                item.carrierName = ci.carrierName;
                item.carrierStatus = ci.carrierStatus;
                item.carrierStatusVariant = deriveVariant(ci.carrierStatus);
                item.trackingNumber = ci.trackingNumber;
                item.carrierLastUpdate = ci.lastUpdateUtc;
                item.carrierLocation = ci.lastLocation;
                item.carrierOutcome = ci.providerOutcome;
                item.carrierNote = ci.statusNote;
                item.isSimulatedCarrier = ci.isSimulated == true;

                if (String.isNotBlank(ci.actualDeliveryDate)) {
                    item.facts.add(new ServiceExplorerFieldFact('Delivered On', ci.actualDeliveryDate, 'Carrier (Simulated)'));
                } else if (String.isNotBlank(ci.estimatedDeliveryDate)) {
                    item.facts.add(new ServiceExplorerFieldFact('Estimated Delivery', ci.estimatedDeliveryDate, 'Carrier (Simulated)'));
                }
            }

            // Optional dated-only vertical timeline (only real dated events; estimated explicitly flagged!)
            if (includeTimeline == true) {
                buildDatedTimeline(ent.apiName, rec, linkedRo, ci, item.timeline);
            }

            // Follow-up button metadata (only actionable where Enhanced Chat v2 sendTextMessage exists; typed alternative always works)
            if (ent.apiName == 'Case' && !item.hasCarrierInfo) {
                item.followUpLabel = 'Check replacement shipping';
                item.followUpPrompt = 'Check replacement and shipment status for case ' + item.publicRef;
            } else if (item.hasCarrierInfo && item.carrierOutcome == 'UNAVAILABLE') {
                item.followUpLabel = 'Retry carrier check';
                item.followUpPrompt = 'Retry carrier status for ' + item.publicRef;
            }

            result.items.add(item);

            String line = pos + '. [' + item.publicRef + '] ' + item.title + ' — CRM: ' + item.crmStatus;
            if (item.hasCarrierInfo) {
                line += ' | Carrier (' + (item.isSimulatedCarrier ? 'Simulated' : 'Live') + '): ' + item.carrierStatus;
                if (String.isNotBlank(item.carrierLastUpdate)) line += ' (Updated ' + item.carrierLastUpdate + ')';
            }
            fallbackLines.add(line);
            pos++;
        }

        result.displayedCount = result.items.size();
        result.totalCount = result.items.size();

        if (anyCarrierUnavailable) {
            result.outcomeType = 'PARTIAL';
            result.hasPartialWarning = true;
            result.partialWarningMessage = 'Verified Salesforce records are shown below, but the simulated external carrier service was temporarily unavailable for one or more shipments.';
        } else if (anyCarrierFound) {
            result.outcomeType = 'COMBINED';
        } else if (result.items.size() == 1) {
            result.outcomeType = 'SINGLE';
        } else {
            result.outcomeType = 'LIST';
        }

        result.summary = result.items.size() == 1
            ? 'Showing 1 verified ' + ent.label.toLowerCase() + ' record.'
            : 'Showing ' + result.items.size() + ' verified ' + ent.label.toLowerCase() + ' records in numbered order.';

        result.textFallback = result.heading + '\n' + String.join(fallbackLines, '\n') +
            (result.hasPartialWarning ? '\nNote: ' + result.partialWarningMessage : '');
        return result;
    }

    private static void buildDatedTimeline(
        String entityApiName,
        SObject rec,
        ReturnOrder linkedRo,
        ServiceDataCarrierService.CarrierItemResult ci,
        List<ServiceExplorerTimelineEvent> timeline
    ) {
        if (entityApiName == 'Case') {
            if (rec.get('CreatedDate') != null) {
                timeline.add(new ServiceExplorerTimelineEvent('Case Opened', ServiceDataQueryEngine.formatFieldValue(rec.get('CreatedDate')), 'Salesforce', false));
            }
            if (rec.get('ClosedDate') != null) {
                timeline.add(new ServiceExplorerTimelineEvent('Case Closed', ServiceDataQueryEngine.formatFieldValue(rec.get('ClosedDate')), 'Salesforce', false));
            }
        } else if (entityApiName == 'Order' && rec.get('EffectiveDate') != null) {
            timeline.add(new ServiceExplorerTimelineEvent('Order Effective', ServiceDataQueryEngine.formatFieldValue(rec.get('EffectiveDate')), 'Salesforce', false));
        } else if (entityApiName == 'ReturnOrder' && rec.get('CreatedDate') != null) {
            timeline.add(new ServiceExplorerTimelineEvent('Replacement Authorized', ServiceDataQueryEngine.formatFieldValue(rec.get('CreatedDate')), 'Salesforce', false));
        } else if (entityApiName == 'Asset' && rec.get('PurchaseDate') != null) {
            timeline.add(new ServiceExplorerTimelineEvent('Purchased', ServiceDataQueryEngine.formatFieldValue(rec.get('PurchaseDate')), 'Salesforce', false));
        }

        if (linkedRo != null && linkedRo.CreatedDate != null) {
            timeline.add(new ServiceExplorerTimelineEvent('Replacement Authorized (' + linkedRo.ReturnOrderNumber + ')', ServiceDataQueryEngine.formatFieldValue(linkedRo.CreatedDate), 'Salesforce', false));
        }
        if (ci != null && ci.providerOutcome == 'SUCCESS') {
            if (String.isNotBlank(ci.actualDeliveryDate)) {
                timeline.add(new ServiceExplorerTimelineEvent('Delivered by Carrier', ci.actualDeliveryDate, 'Carrier (Simulated)', false));
            } else if (String.isNotBlank(ci.estimatedDeliveryDate)) {
                timeline.add(new ServiceExplorerTimelineEvent('Estimated Carrier Delivery', ci.estimatedDeliveryDate, 'Carrier (Simulated)', true));
            }
        }
    }

    private static List<String> defaultFactColumns(String entityApiName, Map<String, ServiceDataCatalogService.ApprovedField> approved) {
        List<String> defaults = new List<String>();
        if (entityApiName == 'Case') defaults = new List<String>{ 'Priority', 'CreatedDate', 'ClosedDate' };
        else if (entityApiName == 'ReturnOrder') defaults = new List<String>{ 'ShipmentType', 'ExpectedArrivalDate', 'CreatedDate' };
        else if (entityApiName == 'Order') defaults = new List<String>{ 'PoNumber', 'EffectiveDate', 'Description' };
        else if (entityApiName == 'Asset') defaults = new List<String>{ 'SerialNumber', 'PurchaseDate', 'UsageEndDate' };
        List<String> ok = new List<String>();
        for (String d : defaults) {
            if (approved.containsKey(d.toLowerCase())) ok.add(d);
        }
        return ok;
    }

    private static String deriveTitle(String entityApiName, SObject rec, String publicRef) {
        if (entityApiName == 'Case' && rec.get('Subject') != null) return String.valueOf(rec.get('Subject'));
        if (entityApiName == 'Asset' && rec.get('Name') != null) return String.valueOf(rec.get('Name'));
        if (entityApiName == 'Order' && rec.get('Description') != null) return String.valueOf(rec.get('Description')).abbreviate(90);
        if (entityApiName == 'ReturnOrder' && rec.get('Description') != null) return String.valueOf(rec.get('Description')).abbreviate(90);
        return entityApiName + ' ' + publicRef;
    }

    private static String deriveStatus(String entityApiName, SObject rec) {
        try {
            Object st = rec.get('Status');
            if (st != null) return String.valueOf(st);
        } catch (Exception ignored) {}
        return 'Active';
    }

    private static String deriveVariant(String status) {
        if (String.isBlank(status)) return 'neutral';
        String l = status.toLowerCase();
        if (l.contains('delivered') || l.contains('closed') || l.contains('installed') || l.contains('approved')) return 'success';
        if (l.contains('unavailable') || l.contains('exception') || l.contains('escalated') || l.contains('not found')) return 'warning';
        if (l.contains('transit') || l.contains('out for delivery') || l.contains('working') || l.contains('new') || l.contains('submitted')) return 'info';
        return 'neutral';
    }
}
