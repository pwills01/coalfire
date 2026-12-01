%dw 2.0
output application/java
---
{
	syncStatus: if (vars.match) "ACKNOWLEDGED" else "ERROR",
	lastSyncTime: now(),
	netsuiteId: vars.nsDoc.netsuiteId,
	netsuiteNumber: vars.nsDoc.tranId,
	// the NetSuite total including tax: Certinia_vs_NetSuite_Sales_Invoice_Total__c compares it with c2g__InvoiceTotal__c
	netsuiteTotal: vars.nsDoc.total,
	// the Salesforce update ignores "" and null, so success overwrites an earlier error with "OK"
	lastError: if (vars.match) "OK" else "Totals mismatch: net Certinia " ++ (vars.doc.netAmount as String) ++ " vs NetSuite " ++ (vars.nsDoc.netTotal as String)
		++ "; total after tax Certinia " ++ ((vars.certiniaAfter.totalAmount default 0) as String) ++ " vs NetSuite " ++ ((vars.nsDoc.total default 0) as String)
}
