// Idempotent synthetic seed data for Customer Service Data Explorer (CSDE)
// Uses ONLY standard existing org objects: Account, Contact, Asset, Case, Order, ReturnOrder.
// Never modifies unrelated records. Safe to re-run!
// Run: sf apex run --file scripts/apex/seedCsdeDemoData.apex --target-org AgentForceNitin

Map<String, Account> accts = new Map<String, Account>();
for (Account a : [SELECT Id, Name FROM Account WHERE Name IN ('CSDE Northstar Retail', 'CSDE Summit Field Services')]) {
    accts.put(a.Name, a);
}
if (!accts.containsKey('CSDE Northstar Retail')) {
    Account a1 = new Account(Name = 'CSDE Northstar Retail', Type = 'Customer - Direct', Industry = 'Retail', Rating = 'Hot');
    insert a1;
    accts.put(a1.Name, a1);
}
if (!accts.containsKey('CSDE Summit Field Services')) {
    Account a2 = new Account(Name = 'CSDE Summit Field Services', Type = 'Customer - Direct', Industry = 'Utilities', Rating = 'Warm');
    insert a2;
    accts.put(a2.Name, a2);
}

Account northstar = accts.get('CSDE Northstar Retail');
Account summit = accts.get('CSDE Summit Field Services');

Map<String, Contact> contacts = new Map<String, Contact>();
for (Contact c : [SELECT Id, Email, Name FROM Contact WHERE Email IN ('maya.patel@csde-demo.example', 'devon.brooks@csde-demo.example')]) {
    contacts.put(c.Email, c);
}
if (!contacts.containsKey('maya.patel@csde-demo.example')) {
    Contact maya = new Contact(FirstName = 'Maya', LastName = 'Patel', Title = 'Store Operations Lead', Email = 'maya.patel@csde-demo.example', AccountId = northstar.Id);
    insert maya;
    contacts.put(maya.Email, maya);
}
if (!contacts.containsKey('devon.brooks@csde-demo.example')) {
    Contact devon = new Contact(FirstName = 'Devon', LastName = 'Brooks', Title = 'Field Systems Manager', Email = 'devon.brooks@csde-demo.example', AccountId = summit.Id);
    insert devon;
    contacts.put(devon.Email, devon);
}

Contact maya = contacts.get('maya.patel@csde-demo.example');
Contact devon = contacts.get('devon.brooks@csde-demo.example');

// Seed Assets
Asset dockAsset;
Asset printerAsset;
Asset routerAsset;
List<Asset> existingAssets = [SELECT Id, Name, SerialNumber FROM Asset WHERE SerialNumber LIKE 'SN-CSDE-%'];
if (existingAssets.isEmpty()) {
    dockAsset = new Asset(Name = 'Northstar USB-C Dock Gen4', SerialNumber = 'SN-CSDE-7701', Status = 'Installed', AccountId = northstar.Id, ContactId = maya.Id, PurchaseDate = Date.today().addMonths(-8), UsageEndDate = Date.today().addMonths(16));
    printerAsset = new Asset(Name = 'Northstar Thermal Printer Pro', SerialNumber = 'SN-CSDE-7702', Status = 'Installed', AccountId = northstar.Id, ContactId = maya.Id, PurchaseDate = Date.today().addMonths(-5), UsageEndDate = Date.today().addMonths(19));
    routerAsset = new Asset(Name = 'Summit Rugged LTE Router', SerialNumber = 'SN-CSDE-8801', Status = 'Purchased', AccountId = summit.Id, ContactId = devon.Id, PurchaseDate = Date.today().addMonths(-3), UsageEndDate = Date.today().addMonths(21));
    insert new List<Asset>{ dockAsset, printerAsset, routerAsset };
} else {
    for (Asset a : existingAssets) {
        if (a.SerialNumber == 'SN-CSDE-7701') dockAsset = a;
        if (a.SerialNumber == 'SN-CSDE-7702') printerAsset = a;
        if (a.SerialNumber == 'SN-CSDE-8801') routerAsset = a;
    }
}

// Seed Cases, Replacement Orders (PoNumber = carrier key!), and ReturnOrders linking Case <-> Order
if ([SELECT COUNT() FROM Case WHERE Subject LIKE '[CSDE]%'] == 0) {
    // Maya Patel Cases (1 Open + 4 Closed linked to replacements: In Transit, Out for Delivery, Delivered, Unavailable)
    Case mayaOpen = new Case(AccountId = northstar.Id, ContactId = maya.Id, AssetId = printerAsset.Id, Subject = '[CSDE] Barcode Scanner Intermittent Disconnect', Status = 'Working', Priority = 'High', Reason = 'Performance', Origin = 'Web', PotentialLiability__c = 'Yes', SLAViolation__c = 'No', EngineeringReqNumber__c = 'ENG-9041');
    Case mayaClosed1 = new Case(AccountId = northstar.Id, ContactId = maya.Id, AssetId = dockAsset.Id, Subject = '[CSDE] Docking Station Power Failure', Status = 'Closed', Priority = 'High', Reason = 'Breakdown', Origin = 'Web', PotentialLiability__c = 'Yes', SLAViolation__c = 'No', EngineeringReqNumber__c = 'ENG-9042');
    Case mayaClosed2 = new Case(AccountId = northstar.Id, ContactId = maya.Id, AssetId = printerAsset.Id, Subject = '[CSDE] Thermal Printer Feed Jam', Status = 'Closed', Priority = 'Medium', Reason = 'Breakdown', Origin = 'Web', PotentialLiability__c = 'No', SLAViolation__c = 'No', EngineeringReqNumber__c = 'ENG-9043');
    Case mayaClosed3 = new Case(AccountId = northstar.Id, ContactId = maya.Id, AssetId = dockAsset.Id, Subject = '[CSDE] POS Display Flicker', Status = 'Closed', Priority = 'Low', Reason = 'Installation', Origin = 'Email', PotentialLiability__c = 'No', SLAViolation__c = 'No', EngineeringReqNumber__c = 'ENG-9044');
    Case mayaClosed4 = new Case(AccountId = northstar.Id, ContactId = maya.Id, AssetId = printerAsset.Id, Subject = '[CSDE] Card Reader Firmware Fault', Status = 'Closed', Priority = 'High', Reason = 'Breakdown', Origin = 'Web', PotentialLiability__c = 'Yes', SLAViolation__c = 'Yes', EngineeringReqNumber__c = 'ENG-9045');

    // Devon Brooks Cases (1 Open + 2 Closed linked to replacements: In Transit + No Match)
    Case devonOpen = new Case(AccountId = summit.Id, ContactId = devon.Id, AssetId = routerAsset.Id, Subject = '[CSDE] Field Tablet Battery Drain', Status = 'New', Priority = 'Medium', Reason = 'Performance', Origin = 'Phone', PotentialLiability__c = 'No', SLAViolation__c = 'Yes', EngineeringReqNumber__c = 'ENG-9088');
    Case devonClosed1 = new Case(AccountId = summit.Id, ContactId = devon.Id, AssetId = routerAsset.Id, Subject = '[CSDE] Rugged Router Antenna Break', Status = 'Closed', Priority = 'High', Reason = 'Breakdown', Origin = 'Web', PotentialLiability__c = 'Yes', SLAViolation__c = 'No', EngineeringReqNumber__c = 'ENG-9089');
    Case devonClosed2 = new Case(AccountId = summit.Id, ContactId = devon.Id, AssetId = routerAsset.Id, Subject = '[CSDE] Sensor Hub Calibration Return', Status = 'Closed', Priority = 'Low', Reason = 'Equipment Design', Origin = 'Email', PotentialLiability__c = 'No', SLAViolation__c = 'No', EngineeringReqNumber__c = 'ENG-9090');

    insert new List<Case>{ mayaOpen, mayaClosed1, mayaClosed2, mayaClosed3, mayaClosed4, devonOpen, devonClosed1, devonClosed2 };

    // Replacement Orders keyed via standard Order.PoNumber -> Mock_Carrier_Event__mdt.Lookup_Reference__c
    Order ord101 = new Order(AccountId = northstar.Id, ShipToContactId = maya.Id, EffectiveDate = Date.today().addDays(-4), Status = 'Draft', PoNumber = 'RPL-CSDE-101', Description = 'Replacement USB-C Dock Gen4');
    Order ord102 = new Order(AccountId = northstar.Id, ShipToContactId = maya.Id, EffectiveDate = Date.today().addDays(-2), Status = 'Draft', PoNumber = 'RPL-CSDE-102', Description = 'Replacement Thermal Printer Pro');
    Order ord103 = new Order(AccountId = northstar.Id, ShipToContactId = maya.Id, EffectiveDate = Date.today().addDays(-12), Status = 'Draft', PoNumber = 'RPL-CSDE-103', Description = 'Replacement POS Display Cable Kit');
    Order ord104 = new Order(AccountId = northstar.Id, ShipToContactId = maya.Id, EffectiveDate = Date.today().addDays(-3), Status = 'Draft', PoNumber = 'RPL-CSDE-104', Description = 'Replacement EMV Card Reader Unit');
    Order ord201 = new Order(AccountId = summit.Id, ShipToContactId = devon.Id, EffectiveDate = Date.today().addDays(-3), Status = 'Draft', PoNumber = 'RPL-CSDE-201', Description = 'Replacement Rugged LTE Antenna Assembly');
    Order ord202 = new Order(AccountId = summit.Id, ShipToContactId = devon.Id, EffectiveDate = Date.today().addDays(-1), Status = 'Draft', PoNumber = 'RPL-CSDE-202', Description = 'Replacement Field Sensor Hub');
    insert new List<Order>{ ord101, ord102, ord103, ord104, ord201, ord202 };

    // Standard ReturnOrder records natively linking CaseId <-> OrderId (zero custom schema!)
    insert new List<ReturnOrder>{
        new ReturnOrder(AccountId = northstar.Id, ContactId = maya.Id, CaseId = mayaClosed1.Id, OrderId = ord101.Id, Status = 'Submitted', ExpectedArrivalDate = Datetime.now().addDays(2), Description = 'Warranty replacement for Docking Station Power Failure'),
        new ReturnOrder(AccountId = northstar.Id, ContactId = maya.Id, CaseId = mayaClosed2.Id, OrderId = ord102.Id, Status = 'Submitted', ExpectedArrivalDate = Datetime.now(), Description = 'Warranty replacement for Thermal Printer Feed Jam'),
        new ReturnOrder(AccountId = northstar.Id, ContactId = maya.Id, CaseId = mayaClosed3.Id, OrderId = ord103.Id, Status = 'Closed', ExpectedArrivalDate = Datetime.now().addDays(-7), Description = 'Completed replacement for POS Display Flicker'),
        new ReturnOrder(AccountId = northstar.Id, ContactId = maya.Id, CaseId = mayaClosed4.Id, OrderId = ord104.Id, Status = 'Submitted', ExpectedArrivalDate = Datetime.now().addDays(3), Description = 'Replacement for Card Reader Firmware Fault (carrier outage test)'),
        new ReturnOrder(AccountId = summit.Id, ContactId = devon.Id, CaseId = devonClosed1.Id, OrderId = ord201.Id, Status = 'Submitted', ExpectedArrivalDate = Datetime.now().addDays(3), Description = 'Warranty replacement for Rugged Router Antenna Break'),
        new ReturnOrder(AccountId = summit.Id, ContactId = devon.Id, CaseId = devonClosed2.Id, OrderId = ord202.Id, Status = 'Submitted', ExpectedArrivalDate = Datetime.now().addDays(5), Description = 'Replacement for Sensor Hub (unknown carrier reference test)')
    };
}

List<Case> seeded = [SELECT CaseNumber, Subject, Status, Contact.Name FROM Case WHERE Subject LIKE '[CSDE]%' ORDER BY Contact.Name, Status, CaseNumber];
System.debug('=== CSDE SEED DATA READY ===');
System.debug('Maya ContactId=' + maya.Id + ' | Devon ContactId=' + devon.Id);
for (Case c : seeded) {
    System.debug(c.Contact.Name + ' | ' + c.CaseNumber + ' | ' + c.Status + ' | ' + c.Subject);
}
