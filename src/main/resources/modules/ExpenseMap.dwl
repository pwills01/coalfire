%dw 2.0
import modules::ExpenseKeys
import modules::ExpenseSplit
import modules::ExpenseFilters
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Maps one Emburse line (one allocation) to a Certinia Expense candidate.
 * Field API names come from configuration (cfg), never hardcoded in flows:
 *   cfg.lineExternalIdField   e.g. Emburse_Line_ID__c (created in the staging sandbox 2026-11-17)
 * start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (line key and report number, 2026-11-17)
 *   The value written to cfg.lineExternalIdField is <lineItemId>-<allocation key>, for example <36-character GUID>-12345 (ExpenseKeys::lineKey),
 *   not the bare GUID: one Emburse line split over several projects gives one expense per allocation.
 *   cfg.reportNumberField     optional; Certinia field for the human-readable Emburse report number (reportId, e.g. PR0055285833)
 * end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (line key and report number, 2026-11-17)
 *   cfg.allocationKeyField    e.g. number (the SPP project id, Trent Reese email 2026-11-05)
 * crosswalk: object { "<Emburse expense type>": "<Certinia pse__Type__c>" }. Looked up by the display name
 * (expenseItemTypeDisplayName, the key Coalfire's SPP mapping uses) and then by the code (expenseItemType).
 * Expense_Type_Crosswalk__mdt (Salesforce, read by sys-certinia-get-expense-crosswalk-subflow) holds the mapping; a type missing from it, or inactive, holds as TYPE_UNMAPPED.
 * Amounts and currency follow cfg.currencyMode (see ExpenseSplit): no FX math, Certinia converts.
 * Update 2026-11-17 (confirmations in Trent Reese's email, mapping workbook v2.0):
 *   - pse__Description__c = businessPurpose (the system "description" text is not written until Coalfire decides)
 *   - pse__Non_Reimbursible__c = firmPaid (cfg.mapNonReimbursable)
 *   - internal allocations (clientNumber = cfg.internalClientNumber) are never billable
 *   - client allocations with no "billables" UDA are held as BILLABLE_FLAG_MISSING (cfg.holdMissingBillable)
 */

// Text trimmed to Certinia's 255 limit; truncated = true is reported, never silent
// NOTE: in DataWeave "abc"[0 to 9] is null (range past the end), so only slice when the text is longer
fun clip(text, max) = do {
	var s = text default ""
	---
	if (sizeOf(s) > max) s[0 to (max - 1)] else s
}

// Text hygiene (workbook P-18): trim and collapse all whitespace, including line breaks
fun clean(text) = trim(((text default "") as String) replace /\s+/ with " ")

fun description(line) = clean(line.businessPurpose)

// Billable flag from the "billables" UDA (Yes/No). null when absent: rule undecided, field omitted
fun billableOf(line) = do {
	var uda = (line.udas default []) filter ($.udaName == "billables")
	var code = uda[0].entityValue.code default null
	---
	if (code == "Yes") true else if (code == "No") false else null
}

// Certinia's pse__Type__c picklist is unrestricted: it would accept any text silently. When
// cfg.allowedTypes is set (the 17 values of the org), a crosswalk value outside it is held, never written.
// An empty or missing list switches the check off.
fun typeIsAllowed(certType, cfg) = isEmpty(cfg.allowedTypes default []) or ((cfg.allowedTypes default []) contains certType)

fun certiniaType(line, crosswalk) =
	if (isEmpty(line.expenseItemTypeDisplayName default "")) (crosswalk[line.expenseItemType default ""] default null)
	else (crosswalk[line.expenseItemTypeDisplayName] default (crosswalk[line.expenseItemType default ""] default null))

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number parameter, 2026-11-17)
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report name parameter, 2026-11-24)
fun candidate(line, alloc, ownerId, cfg, crosswalk, reportNumber = null, reportName = null, ownerName = null) = do { // CRTN-234/245 2026-12-04: ownerName for the data-gap register
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report name parameter, 2026-11-24)
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number parameter, 2026-11-17)
	var desc = description(line)
	var key = ExpenseKeys::lineKey(line, alloc, cfg)
	var projKey = ExpenseKeys::projectKey(alloc, cfg)
	var expenseDate = line.transactionDate default ""
	var certType = certiniaType(line, crosswalk)
	var currency = ExpenseSplit::lineCurrency(line, cfg)
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (original and reimbursement currency, 2026-11-24)
	var reimbCurrency = ExpenseSplit::reimbursementCurrency(line)
	var reimbAmount = ExpenseSplit::reimbursementAmount(line, alloc)
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (original and reimbursement currency, 2026-11-24)
	// start - CRTN-234/245 - Sudarshan -  original-currency per-allocation amount (Q-136, 2026-12-17)
	// allocationAmount(alloc, cfg) is in the converted currency in the non-reimbursement branch (Q-136), so it cannot be
	// used as the "original receipt" amount next to currency = line.currencySpent. originalAllocationAmount splits the
	// line's own original total across allocations instead; in REIMBURSEMENT mode nothing changes (amountSpentApproved).
	var recordAmount = if (ExpenseSplit::isReimbursement(cfg)) ExpenseSplit::allocationAmount(alloc, cfg) else ExpenseSplit::originalAllocationAmount(line, alloc)
	// end - CRTN-234/245 - Sudarshan -  original-currency per-allocation amount (Q-136, 2026-12-17)
	var internal = ExpenseFilters::isInternal(alloc, cfg)
	var uda = billableOf(line)
	var billable = if (internal) false else uda
	---
	{
		lineKey: key,
		resourceKey: ownerId,
		resourceName: ownerName, // CRTN-234/245 2026-12-04: Emburse owner name, shown in the data-gap register only (never written to Certinia)
		projectKey: projKey,
		milestoneKey: ExpenseKeys::milestoneKey(alloc, cfg), // CRTN-234/245 2026-11-25: allocationId = milestone id
		// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report key and name, 2026-11-24)
		// reportNumber is the Emburse report id (PR...). Under report.model=PER_EMBURSE_REPORT it IS the report key; reportName becomes the report Name.
		reportKey: ExpenseKeys::reportKey(ownerId, projKey, expenseDate, currency, cfg, reportNumber),
		reportName: reportName,
		// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (original and reimbursement currency, 2026-11-24)
		reimbursementCurrency: reimbCurrency,
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (original and reimbursement currency, 2026-11-24)
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report key and name, 2026-11-24)
		// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number, 2026-11-17)
		reportNumber: reportNumber,
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number, 2026-11-17)
		typeUnmapped: certType == null,
		typeNotAllowed: (certType != null) and (not typeIsAllowed(certType, cfg)),
		billableMissing: (not internal) and (uda == null) and (cfg.holdMissingBillable default false),
		descriptionTruncated: sizeOf(desc) > 255,
		record: {
			(cfg.lineExternalIdField default "Emburse_Line_ID__c"): key,
			pse__Amount__c: recordAmount,
			CurrencyIsoCode: currency,
			pse__Expense_Date__c: expenseDate[0 to 9],
			// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (original and reimbursement currency, 2026-11-24)
			(pse__Reimbursement_Currency__c: reimbCurrency) if ExpenseSplit::isBoth(cfg),
			(pse__Reimbursement_Amount__c: reimbAmount) if ExpenseSplit::isBoth(cfg),
			(pse__Exchange_Rate_Resource_Defined__c: ExpenseSplit::exchangeRate(recordAmount, currency, reimbAmount, reimbCurrency)) if ExpenseSplit::isBoth(cfg),
			// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (original and reimbursement currency, 2026-11-24)
			pse__Description__c: clip(desc, 255),
			pse__Type__c: certType,
			pse__Billable__c: billable,
			(pse__Non_Reimbursible__c: line.firmPaid) if ((cfg.mapNonReimbursable default false) and (line.firmPaid != null))
		} filterObject ($ != null)
	}
}

/**
 * Whole pipeline for one line: eligibility first, then allocation-level exclusions, then one candidate per remaining allocation.
 * Returns { lineItemId, hold: { outcome, reason } | null, candidates: [...], allocationHolds: [{ lineKey, outcome, reason }] }.
 * A missing owner holds the line as RESOURCE_NOT_FOUND; an unmapped type holds it as TYPE_UNMAPPED; a client allocation
 * without the billables UDA holds it as BILLABLE_FLAG_MISSING. Those checks apply only when a candidate remains.
 */
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number parameter, 2026-11-17)
fun process(line, ownerId, cfg, crosswalk, reportNumber = null, reportName = null, ownerName = null) = do { // CRTN-234/245 2026-12-04: ownerName
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number parameter, 2026-11-17)
	var eligibility = ExpenseFilters::evaluate(line, cfg)
	var splits = ExpenseSplit::splitLine(line) map (s) -> { s: s, excluded: ExpenseFilters::evaluateAllocation(s.line, s.alloc, ownerId, cfg) }
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number passed to the candidate, 2026-11-17)
	var cands = (splits filter ($.excluded == null)) map (x) -> candidate(x.s.line, x.s.alloc, ownerId, cfg, crosswalk, reportNumber, reportName, ownerName)
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number passed to the candidate, 2026-11-17)
	var excludedAllocations = (splits filter ($.excluded != null)) map (x) ->
		{ lineKey: ExpenseKeys::lineKey(x.s.line, x.s.alloc, cfg), outcome: x.excluded.outcome, reason: x.excluded.reason }
	var hasCandidates = not isEmpty(cands)
	var hold =
		if (eligibility != null) eligibility
		else if (hasCandidates and isEmpty(ownerId default "")) { outcome: "REJECTED", reason: "RESOURCE_NOT_FOUND" }
		else if (not isEmpty(cands filter ($.typeUnmapped))) { outcome: "REJECTED", reason: "TYPE_UNMAPPED" }
		else if (not isEmpty(cands filter ($.typeNotAllowed))) { outcome: "REJECTED", reason: "TYPE_NOT_ALLOWED" }
		else if (not isEmpty(cands filter ($.billableMissing))) { outcome: "REJECTED", reason: "BILLABLE_FLAG_MISSING" }
		else null
	---
	{
		lineItemId: line.lineItemId,
		hold: hold,
		candidates: if (hold == null) cands else [],
		allocationHolds: if (hold == null) excludedAllocations else []
	}
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration
