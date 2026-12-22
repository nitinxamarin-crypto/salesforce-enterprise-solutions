@IsTest
private class ServiceDataExplorerTest {

    @TestSetup
    static void setupData() {
        Account a1 = new Account(Name = 'Test Northstar Retail', Type = 'Customer - Direct', Rating = 'Hot');
        Account a2 = new Account(Name = 'Test Summit Field', Type = 'Customer - Direct', Rating = 'Warm');
        insert new List<Account>{ a1, a2 };

        Contact maya = new Contact(FirstName = 'Maya', LastName = 'Patel', Email = 'maya.test@csde.example', AccountId = a1.Id);
        Contact devon = new Contact(FirstName = 'Devon', LastName = 'Brooks', Email = 'devon.test@csde.example', AccountId = a2.Id);
        insert new List<Contact>{ maya, devon };

        Asset dock = new Asset(Name = 'Northstar USB-C Dock', SerialNumber = 'SN-TEST-1', Status = 'Installed', AccountId = a1.Id, ContactId = maya.Id, PurchaseDate = Date.today().addDays(-40));
        insert dock;

        Case mayaOpen = new Case(AccountId = a1.Id, ContactId = maya.Id, AssetId = dock.Id, Subject = 'Scanner Disconnect', Status = 'Working', Priority = 'High', PotentialLiability__c = 'Yes', EngineeringReqNumber__c = 'ENG-111');
        Case mayaClosedInTransit = new Case(AccountId = a1.Id, ContactId = maya.Id, AssetId = dock.Id, Subject = 'Dock Power Failure', Status = 'Closed', Priority = 'High', PotentialLiability__c = 'Yes', EngineeringReqNumber__c = 'ENG-222');
        Case mayaClosedOutage = new Case(AccountId = a1.Id, ContactId = maya.Id, Subject = 'Card Reader Fault', Status = 'Closed', Priority = 'Medium');
        Case devonClosed = new Case(AccountId = a2.Id, ContactId = devon.Id, Subject = 'Router Antenna Break', Status = 'Closed', Priority = 'High', PotentialLiability__c = 'No', EngineeringReqNumber__c = 'ENG-333');
        insert new List<Case>{ mayaOpen, mayaClosedInTransit, mayaClosedOutage, devonClosed };

        Order o101 = new Order(AccountId = a1.Id, ShipToContactId = maya.Id, EffectiveDate = Date.today().addDays(-3), Status = 'Draft', PoNumber = 'RPL-CSDE-101', Description = 'Replacement Dock');
        Order o104 = new Order(AccountId = a1.Id, ShipToContactId = maya.Id, EffectiveDate = Date.today().addDays(-2), Status = 'Draft', PoNumber = 'RPL-CSDE-104', Description = 'Replacement Reader');
        Order o201 = new Order(AccountId = a2.Id, ShipToContactId = devon.Id, EffectiveDate = Date.today().addDays(-2), Status = 'Draft', PoNumber = 'RPL-CSDE-201', Description = 'Replacement Antenna');
        Order o202 = new Order(AccountId = a2.Id, ShipToContactId = devon.Id, EffectiveDate = Date.today().addDays(-1), Status = 'Draft', PoNumber = 'RPL-CSDE-202', Description = 'Replacement Hub');
        insert new List<Order>{ o101, o104, o201, o202 };

        insert new List<ReturnOrder>{
            new ReturnOrder(AccountId = a1.Id, ContactId = maya.Id, CaseId = mayaClosedInTransit.Id, OrderId = o101.Id, Status = 'Submitted', ExpectedArrivalDate = Datetime.now().addDays(2)),
            new ReturnOrder(AccountId = a1.Id, ContactId = maya.Id, CaseId = mayaClosedOutage.Id, OrderId = o104.Id, Status = 'Submitted', ExpectedArrivalDate = Datetime.now().addDays(3)),
            new ReturnOrder(AccountId = a2.Id, ContactId = devon.Id, CaseId = devonClosed.Id, OrderId = o201.Id, Status = 'Submitted', ExpectedArrivalDate = Datetime.now().addDays(3))
        };
    }

    @IsTest
    static void testDiscoveryCatalogAudienceSeparationAndSchemaValidation() {
        // Customer catalog must NOT expose Account, Contact, or Case.PotentialLiability__c
        CustomerDiscoverServiceDataAction.Request cReq = new CustomerDiscoverServiceDataAction.Request();
        String custOverview = CustomerDiscoverServiceDataAction.discover(new List<CustomerDiscoverServiceDataAction.Request>{ cReq })[0].catalogJson;
        System.assert(custOverview.contains('ReturnOrder'));
        System.assert(custOverview.contains('LookupCarrierStatus'));
        System.assert(!custOverview.contains('"apiName":"Account"'), 'Customer catalog must not expose Account');

        cReq.entityName = 'Case';
        String custCaseDetail = CustomerDiscoverServiceDataAction.discover(new List<CustomerDiscoverServiceDataAction.Request>{ cReq })[0].catalogJson;
        System.assert(custCaseDetail.contains('IsClosed'));
        System.assert(!custCaseDetail.contains('PotentialLiability__c'), 'Customer must not see internal Case field');

        cReq.entityName = null;
        cReq.operationName = 'LookupCarrierStatus';
        String opDetail = CustomerDiscoverServiceDataAction.discover(new List<CustomerDiscoverServiceDataAction.Request>{ cReq })[0].catalogJson;
        System.assert(opDetail.contains('"isSimulated":true'));

        // Employee catalog DOES expose Account and PotentialLiability__c
        EmployeeDiscoverServiceDataAction.Request eReq = new EmployeeDiscoverServiceDataAction.Request();
        String empOverview = EmployeeDiscoverServiceDataAction.discover(new List<EmployeeDiscoverServiceDataAction.Request>{ eReq })[0].catalogJson;
        System.assert(empOverview.contains('"apiName":"Account"'));

        eReq.entityName = 'Case';
        String empCaseDetail = EmployeeDiscoverServiceDataAction.discover(new List<EmployeeDiscoverServiceDataAction.Request>{ eReq })[0].catalogJson;
        System.assert(empCaseDetail.contains('PotentialLiability__c'));
    }

    @IsTest
    static void testCustomerEntitlementIsolationAndCrossCustomerDenial() {
        Contact maya = [SELECT Id FROM Contact WHERE Email = 'maya.test@csde.example' LIMIT 1];
        Case devonCase = [SELECT CaseNumber FROM Case WHERE Subject = 'Router Antenna Break' LIMIT 1];

        // 1. Unverified session must be rejected cleanly
        CustomerQueryServiceRecordsAction.Request unauth = new CustomerQueryServiceRecordsAction.Request();
        unauth.queryPlanJson = '{"entity":"Case","fields":["CaseNumber","Status"]}';
        String unauthJson = CustomerQueryServiceRecordsAction.query(new List<CustomerQueryServiceRecordsAction.Request>{ unauth })[0].resultJson;
        System.assert(unauthJson.contains('UNAUTHORIZED'));

        // 2. Maya asking for Devon's exact CaseNumber receives ZERO records (no leak/confirmation)
        CustomerQueryServiceRecordsAction.Request crossReq = new CustomerQueryServiceRecordsAction.Request();
        crossReq.verifiedContactId = maya.Id;
        crossReq.queryPlanJson = '{"entity":"Case","fields":["CaseNumber","Subject","Status"],"filters":[{"field":"CaseNumber","operator":"=","value":"' + devonCase.CaseNumber + '"}]}';
        String crossJson = CustomerQueryServiceRecordsAction.query(new List<CustomerQueryServiceRecordsAction.Request>{ crossReq })[0].resultJson;
        Map<String, Object> crossMap = (Map<String, Object>) JSON.deserializeUntyped(crossJson);
        System.assertEquals('EMPTY', crossMap.get('sourceStatus'));
        System.assertEquals(0, Integer.valueOf(String.valueOf(crossMap.get('totalReturned'))));

        // 3. Maya asking for Devon's carrier reference receives NOT_AUTHORIZED
        CustomerLookupCarrierAction.Request crossCarrier = new CustomerLookupCarrierAction.Request();
        crossCarrier.verifiedContactId = maya.Id;
        crossCarrier.entityType = 'Order';
        crossCarrier.publicReferences = 'RPL-CSDE-201';
        String ccJson = CustomerLookupCarrierAction.lookup(new List<CustomerLookupCarrierAction.Request>{ crossCarrier })[0].carrierResultJson;
        System.assert(ccJson.contains('NOT_AUTHORIZED'));
        System.assert(!ccJson.contains('Chicago'), 'Must not leak Devon carrier location');
    }

    @IsTest
    static void testRelationshipTraversalDateFiltersAndValidationGuards() {
        Contact maya = [SELECT Id FROM Contact WHERE Email = 'maya.test@csde.example' LIMIT 1];

        // Nested traversal: Case -> ReturnOrder (CHILD) -> Order (PARENT)
        String nestedPlan = '{"entity":"Case","fields":["CaseNumber","Subject","Status","IsClosed","CreatedDate"],' +
            '"filters":[{"field":"IsClosed","operator":"=","value":true},{"field":"CreatedDate","operator":"DATE_RANGE","value":"THIS_MONTH"}],' +
            '"sortBy":"CreatedDate","sortDirection":"DESC","limit":5,' +
            '"relatedLookups":[{"entity":"ReturnOrder","relationshipField":"CaseId","direction":"CHILD","fields":["ReturnOrderNumber","Status"],' +
            '"nestedLookups":[{"entity":"Order","relationshipField":"OrderId","direction":"PARENT","fields":["OrderNumber","PoNumber"]}]}]}';

        CustomerQueryServiceRecordsAction.Request qReq = new CustomerQueryServiceRecordsAction.Request();
        qReq.verifiedContactId = maya.Id;
        qReq.queryPlanJson = nestedPlan;
        String resJson = CustomerQueryServiceRecordsAction.query(new List<CustomerQueryServiceRecordsAction.Request>{ qReq })[0].resultJson;
        System.assert(resJson.contains('RPL-CSDE-101'), 'Should traverse Case -> ReturnOrder -> Order.PoNumber');
        System.assert(resJson.contains('"sourceStatus":"OK"'));

        // Validation guards: invalid entity, invalid operator, invalid sort, raw SOQL attempt
        ServiceDataAuthService.AuthContext empAuth = ServiceDataAuthService.resolveEmployee();
        System.assertEquals('VALIDATION_ERROR', ServiceDataQueryEngine.executePlanJson('SELECT Id FROM User', empAuth).sourceStatus);
        System.assertEquals('VALIDATION_ERROR', ServiceDataQueryEngine.executePlanJson('{"entity":"User"}', empAuth).sourceStatus);
        System.assertEquals('VALIDATION_ERROR', ServiceDataQueryEngine.executePlanJson('{"entity":"Case","filters":[{"field":"Status","operator":"LIKE_RAW","value":"New"}]}', empAuth).sourceStatus);
        System.assertEquals('VALIDATION_ERROR', ServiceDataQueryEngine.executePlanJson('{"entity":"Case","sortBy":"Description"}', empAuth).sourceStatus);
        System.assertEquals('VALIDATION_ERROR', ServiceDataQueryEngine.executePlanJson('{"entity":"Case","filters":[{"field":"CreatedDate","operator":"DATE_RANGE","value":"INVALID_RANGE"}]}', empAuth).sourceStatus);

        // Valid relative date ranges
        System.assertEquals(true, ServiceDataQueryEngine.executePlanJson('{"entity":"Case","filters":[{"field":"CreatedDate","operator":"DATE_RANGE","value":"LAST_MONTH"}]}', empAuth).success);
        System.assertEquals(true, ServiceDataQueryEngine.executePlanJson('{"entity":"Case","filters":[{"field":"CreatedDate","operator":"DATE_RANGE","value":"LAST_N_DAYS:14"}]}', empAuth).success);
    }

    @IsTest
    static void testCarrierOutcomesAndPresentationPayloads() {
        Contact maya = [SELECT Id FROM Contact WHERE Email = 'maya.test@csde.example' LIMIT 1];
        Case cTransit = [SELECT CaseNumber FROM Case WHERE Subject = 'Dock Power Failure' LIMIT 1];
        Case cOutage = [SELECT CaseNumber FROM Case WHERE Subject = 'Card Reader Fault' LIMIT 1];

        // 1. Combined CRM + Carrier + Timeline payload (SINGLE/COMBINED)
        CustomerPresentExplorerResultAction.Request p1 = new CustomerPresentExplorerResultAction.Request();
        p1.verifiedContactId = maya.Id;
        p1.entityType = 'Case';
        p1.publicReferences = cTransit.CaseNumber;
        p1.displayFields = 'Priority,CreatedDate,ClosedDate';
        p1.includeCarrierStatus = true;
        p1.includeTimeline = true;
        p1.heading = 'Replacement Tracking';

        ServiceExplorerDisplayResult dr1 = CustomerPresentExplorerResultAction.present(
            new List<CustomerPresentExplorerResultAction.Request>{ p1 }
        )[0].displayResult;
        System.assertEquals('COMBINED', dr1.outcomeType);
        System.assertEquals(1, dr1.items.size());
        System.assertEquals('In Transit', dr1.items[0].carrierStatus);
        System.assertEquals(true, dr1.items[0].isSimulatedCarrier);
        System.assert(dr1.items[0].timeline.size() >= 2, 'Should include dated timeline events');
        System.assert(String.isNotBlank(dr1.textFallback));

        // 2. Carrier Outage -> PARTIAL outcome still displays verified Salesforce Case facts!
        CustomerPresentExplorerResultAction.Request pOut = new CustomerPresentExplorerResultAction.Request();
        pOut.verifiedContactId = maya.Id;
        pOut.entityType = 'Case';
        pOut.publicReferences = cTransit.CaseNumber + ',' + cOutage.CaseNumber;
        pOut.includeCarrierStatus = true;
        ServiceExplorerDisplayResult drOut = CustomerPresentExplorerResultAction.present(
            new List<CustomerPresentExplorerResultAction.Request>{ pOut }
        )[0].displayResult;
        System.assertEquals('PARTIAL', drOut.outcomeType);
        System.assertEquals(true, drOut.hasPartialWarning);
        System.assertEquals(2, drOut.items.size());

        // 3. Clarification payload
        CustomerPresentExplorerResultAction.Request pClar = new CustomerPresentExplorerResultAction.Request();
        pClar.verifiedContactId = maya.Id;
        pClar.clarificationPrompt = 'Which item are you checking on?';
        pClar.clarificationOptions = 'Open support cases,Replacement shipments,Recent orders';
        ServiceExplorerDisplayResult drClar = CustomerPresentExplorerResultAction.present(
            new List<CustomerPresentExplorerResultAction.Request>{ pClar }
        )[0].displayResult;
        System.assertEquals('CLARIFICATION', drClar.outcomeType);
        System.assertEquals(3, drClar.clarificationOptions.size());

        // 4. Employee batch carrier lookup covering SUCCESS + NO_MATCH + Global Outage simulation
        EmployeeLookupCarrierAction.Request eCar = new EmployeeLookupCarrierAction.Request();
        eCar.entityType = 'Order';
        eCar.publicReferences = 'RPL-CSDE-201,RPL-CSDE-202';
        String eCarJson = EmployeeLookupCarrierAction.lookup(new List<EmployeeLookupCarrierAction.Request>{ eCar })[0].carrierResultJson;
        System.assert(eCarJson.contains('In Transit'));
        System.assert(eCarJson.contains('NO_MATCH'));

        MockCarrierStatusProvider.simulateGlobalOutage = true;
        String outageJson = EmployeeLookupCarrierAction.lookup(new List<EmployeeLookupCarrierAction.Request>{ eCar })[0].carrierResultJson;
        System.assert(outageJson.contains('UNAVAILABLE'));
        MockCarrierStatusProvider.simulateGlobalOutage = false;
    }

    @IsTest
    static void testEmployeeCrossCustomerAccessAndRestrictedFieldFls() {
        // Admin employee sees both Maya and Devon cases AND EmployeePresentExplorerResultAction renders LIST
        EmployeeQueryServiceRecordsAction.Request eq = new EmployeeQueryServiceRecordsAction.Request();
        eq.queryPlanJson = '{"entity":"Case","fields":["CaseNumber","Subject","Status","PotentialLiability__c"],"limit":10}';
        String empJson = EmployeeQueryServiceRecordsAction.query(new List<EmployeeQueryServiceRecordsAction.Request>{ eq })[0].resultJson;
        System.assert(empJson.contains('Scanner Disconnect'));
        System.assert(empJson.contains('Router Antenna Break'));
        System.assert(empJson.contains('PotentialLiability__c'));

        // Restricted user without EngineeringReqNumber__c FLS gets it reported in restrictedFields
        Profile minP = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce' LIMIT 1];
        String uniq = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        User empUser = new User(
            FirstName = 'Support', LastName = 'Rep',
            Email = 'rep.' + uniq + '@csde.example',
            Username = 'rep.' + uniq + '@csde.example.test',
            Alias = 'srep', TimeZoneSidKey = 'America/New_York',
            LocaleSidKey = 'en_US', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US',
            ProfileId = minP.Id
        );
        insert empUser;
        PermissionSet ps = [SELECT Id FROM PermissionSet WHERE Name = 'CSDE_Employee_Agent_PS' LIMIT 1];
        insert new PermissionSetAssignment(AssigneeId = empUser.Id, PermissionSetId = ps.Id);

        System.runAs(empUser) {
            EmployeeQueryServiceRecordsAction.Request flsReq = new EmployeeQueryServiceRecordsAction.Request();
            flsReq.queryPlanJson = '{"entity":"Case","fields":["CaseNumber","Status","PotentialLiability__c","EngineeringReqNumber__c"],"limit":5}';
            String flsJson = EmployeeQueryServiceRecordsAction.query(new List<EmployeeQueryServiceRecordsAction.Request>{ flsReq })[0].resultJson;
            System.assert(flsJson.contains('EngineeringReqNumber__c'), 'Restricted field should be surfaced in restrictedFields');
            System.assert(!flsJson.contains('ENG-111'), 'Restricted field value must never leak');
        }
    }
}
