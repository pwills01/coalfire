%dw 2.0
output application/java
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Query parameters for the two Emburse reads in sys-emburse-get-expense-reports-subflow (all values are Strings:
 * the HTTP connector rejects arrays).
 *  - vars.emburseWindow = { submitDate: "yyyy-MM-dd", offset: 0 }  -> GET /v3/expense-reports (one page of one day)
 *  - vars.emburseWindow = { reportId: "PR..." }                   -> GET /v3/expense-reports/{reportId}/line-items
 * No reportStatus filter on the report list on purpose: Emburse routes line items independently, so a report that is
 * still "Pending Approval" can already hold Approved lines. The line-items call asks for emburse.lineStatus only.
 * Verified in QA: the report list holds lineItemIds, not lines, even with includeCollections=LINE_ITEMS.
 * Swagger: limit default 10, offset is capped at 100, so the caller narrows by date, not by deep paging.
 */
---
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (get one report by id, 2026-11-24)
// vars.emburseWindow = { reportHeaderId: "PR..." } -> GET /v3/expense-reports/{reportId} (the report header, no query parameters).
// Used by the manual run by report id. The response shape (array of ExpenseReportV3 per the swagger) is still to be confirmed in QA.
if (not isEmpty(vars.emburseWindow.reportHeaderId default ""))
	{}
else if (not isEmpty(vars.emburseWindow.reportId default ""))
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (get one report by id, 2026-11-24)
	{
		// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (confirmations 2026-11-17)
		// Blank emburse.lineStatus = no status filter: the swagger filter enum has no "Partially Paid", so the status list is applied in ExpenseFilters
		(lineItemStatus: p('emburse.lineStatus') as String) if (not isEmpty(p('emburse.lineStatus') default "")),
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (confirmations 2026-11-17)
		limit: p('emburse.lineItemsLimit') as String,
		offset: (vars.emburseWindow.offset default 0) as String
	}
else
	{
		// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (confirmations 2026-11-17)
		// Date filter of the report list: submitDate (proven in QA) or exportDate (swagger; Trent selects by exportDate, to be proven in QA)
		// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (G3, 2026-11-27): the scan pass names its filter in emburseWindow.dateFilter; without it the single emburse.reportDateFilter applies
		(((vars.emburseWindow.dateFilter default (p('emburse.reportDateFilter') as String)) as String): vars.emburseWindow.submitDate as String)
			if (not isEmpty(vars.emburseWindow.submitDate default "")),
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (G3, 2026-11-27)
		// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (owner scan, Q-114, 2026-11-27): the report owner's employee number, proven in QA with and without a date
		(ownerUniqueId: vars.emburseWindow.ownerId as String) if (not isEmpty(vars.emburseWindow.ownerId default "")),
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (owner scan, Q-114, 2026-11-27)
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (confirmations 2026-11-17)
		limit: p('emburse.pageSize') as String,
		offset: (vars.emburseWindow.offset default 0) as String
	}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration
