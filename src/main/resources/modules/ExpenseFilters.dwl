%dw 2.0
import modules::ExpenseSplit
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Eligibility checks for Emburse lines. Business rejects are outcome objects, never exceptions.
 * Unknown rules HOLD (REJECTED + FILTER_UNDECIDED), they are never silently imported.
 *
 * evaluate (line level) returns null when the line may continue, otherwise { outcome, reason }.
 * evaluateAllocation (allocation level) returns null or { outcome: "EXCLUDED", reason }.
 *
 * cfg.importLineStatuses    list of lineItemStatus values that are importable. Update 2026-11-17 (Trent Reese email, filter F-01):
 *                           Exported, Paid, Partially Paid. When empty, [cfg.importLineStatus] is used (the original build: Approved)
 * cfg.importLineStatus      single importable status (QA: "Approved"), used only when importLineStatuses is empty
 * cfg.exportStatuses        optional list of allowed exportStatus values; empty = no filter (emburse.importExportStatuses)
 * cfg.currencies            currencies Certinia can store (GBP, EUR, USD)
 * cfg.currencyMode          REIMBURSEMENT | INCURRED, see ExpenseSplit
 * cfg.holdFirmPaidPersonal  true = firm-paid or personal lines are held until Coalfire decides (default when absent). Trent's rules
 *                           now decide them, so dev.config.yaml sets false; personal lines are then excluded (F-07)
 * cfg.internalClientNumber  clientNumber that means "Coalfire internal" (Trent: "1"). Empty = internal rules off
 * cfg.eltPersonIds          reportOwner.uniquePersonId values exempt from the internal card-spend exclusion (F-05)
 */

fun statuses(cfg) =
	if (isEmpty(cfg.importLineStatuses default [])) [cfg.importLineStatus default "Approved"] else cfg.importLineStatuses

// True when the allocation belongs to Coalfire internal spend (clientNumber compared as text, never as a number)
fun isInternal(alloc, cfg) =
	(not isEmpty(cfg.internalClientNumber default "")) and (((alloc.clientNumber default "") as String) == cfg.internalClientNumber)

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (NOT_EXPORTED test and eligibility switches, 2026-11-24)
// A line is NOT exported when exportDate is missing (key not found), empty, or the Emburse placeholder 1900-01-01.
// Used only when cfg.requireExported is true; Approved lines are normally not exported yet, so the default is false.
fun notExported(line) =
	isEmpty(trim((line.exportDate default "") as String)) or (((line.exportDate default "") as String) matches /^1900-01-01.*/)
// The exclusions below (NOT_EXPORTED, PERSONAL, ZERO_AMOUNT, INTERNAL_CARD_SPEND) are switches that default to false
// (client 2026-11-23: import all Approved lines regardless of other attributes). They were always on before 2026-11-24.
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (NOT_EXPORTED test and eligibility switches, 2026-11-24)

fun evaluate(line, cfg) = do {
	var amount = ExpenseSplit::lineAmount(line, cfg)
	var amountBad = if (ExpenseSplit::isReimbursement(cfg)) (amount == null or amount < 0) else (amount == null or amount <= 0)
	---
	if (line.parent default false)
		{ outcome: "EXCLUDED", reason: "PARENT_LINE" }
	else if (not (statuses(cfg) contains (line.lineItemStatus default "")))
		{ outcome: "EXCLUDED", reason: "NOT_APPROVED" }
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (NOT_EXPORTED only when cfg.requireExported, 2026-11-24)
	else if ((cfg.requireExported default false) and notExported(line))
		{ outcome: "EXCLUDED", reason: "NOT_EXPORTED" }
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (NOT_EXPORTED only when cfg.requireExported, 2026-11-24)
	else if ((not isEmpty(cfg.exportStatuses default [])) and (not ((cfg.exportStatuses default []) contains (line.exportStatus default ""))))
		{ outcome: "EXCLUDED", reason: "EXPORT_STATUS_NOT_ELIGIBLE" }
	else if (isEmpty(line.allocations default []))
		{ outcome: "REJECTED", reason: "NO_PROJECT_ALLOCATION" }
	else if (not ExpenseSplit::splitIsValid(line, cfg))
		{ outcome: "REJECTED", reason: "SPLIT_INVALID" }
	else if (not ((line.transactionDate default "") matches /^\d{4}-\d{2}-\d{2}.*/))
		{ outcome: "REJECTED", reason: "DATE_INVALID" }
	else if (amountBad)
		{ outcome: "REJECTED", reason: "AMOUNT_INVALID" }
	else if (not ((cfg.currencies default ["GBP", "EUR", "USD"]) contains (ExpenseSplit::lineCurrency(line, cfg) default "")))
		{ outcome: "REJECTED", reason: "CURRENCY_UNSUPPORTED" }
	else if ((cfg.holdFirmPaidPersonal default true) and ((line.firmPaid default false) or (line.personal default false)))
		{ outcome: "REJECTED", reason: "FILTER_UNDECIDED" }
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (PERSONAL only when cfg.excludePersonal, 2026-11-24)
	else if ((cfg.excludePersonal default false) and (line.personal default false))
		{ outcome: "EXCLUDED", reason: "PERSONAL" }
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (PERSONAL only when cfg.excludePersonal, 2026-11-24)
	else null
}

// Allocation-level exclusions (Trent Reese email, 2026-11-05; filters F-04, F-05, F-07). Evaluated per allocation after the line passed.
//  ZERO_AMOUNT          allocation amount is 0 (filter F-04)
//  PERSONAL             allocation is flagged personal (filter F-07)
//  INTERNAL_CARD_SPEND  firm-paid and internal (clientNumber = cfg.internalClientNumber) unless the owner is on the ELT list (filter F-05)
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (allocation exclusions are switches, 2026-11-24)
// Each rule applies only when its switch is true: cfg.excludeZeroAmount, cfg.excludePersonal, cfg.excludeInternalCard (all default false).
fun evaluateAllocation(line, alloc, ownerId, cfg) =
	if ((cfg.excludeZeroAmount default false) and ((ExpenseSplit::allocationAmount(alloc, cfg) default 0) == 0))
		{ outcome: "EXCLUDED", reason: "ZERO_AMOUNT" }
	else if ((cfg.excludePersonal default false) and (alloc.isPersonal default false))
		{ outcome: "EXCLUDED", reason: "PERSONAL" }
	else if ((cfg.excludeInternalCard default false) and (line.firmPaid default false) and isInternal(alloc, cfg) and (not ((cfg.eltPersonIds default []) contains (ownerId default ""))))
		{ outcome: "EXCLUDED", reason: "INTERNAL_CARD_SPEND" }
	else null
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (allocation exclusions are switches, 2026-11-24)
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration
