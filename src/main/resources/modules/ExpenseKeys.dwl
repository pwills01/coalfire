%dw 2.0
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Idempotency keys. cfg is the import configuration object (see ExpenseMap):
 *   cfg.allocationKeyField  field of the allocation used as the Certinia project key (allocationId)
 *   cfg.reportModel         OPEN_ENDED | MONTHLY
 *   cfg.includeCurrencyInKey  true | false
 */

// Project key taken from the allocation (configurable field name)
fun projectKey(alloc, cfg) = alloc[cfg.allocationKeyField default "allocationId"] default null

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (milestone key, 2026-11-25)
// Milestone key taken from the allocation. Developer decision 2026-11-25: allocations[].allocationId (for example "65556_1") is the milestone id,
// allocations[].number is the project (SPP) number. The field name is config (emburse.milestoneKeyField); blank value = no milestone on the line.
fun milestoneKey(alloc, cfg) = do {
	var field = cfg.milestoneKeyField default "allocationId"
	---
	if (isEmpty(field)) null else (alloc[field] default null)
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (milestone key, 2026-11-25)

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report split key, milestone on the report, 2026-11-26)
// Key that decides which Certinia report a line belongs to when an Emburse report is split. Certinia keeps the Milestone on the REPORT (setting it on
// the report copies it to every expense; approving the report resets each expense to the report's Milestone, tested in staging 2026-11-26), so with
// milestone coding on (cfg.milestoneLookupField set) the split key is the milestone key (allocationId, which starts with the project number);
// a line with no milestone key, or with milestone coding off, splits by project as before.
fun splitKey(projKey, milestoneKey, cfg) =
	if ((not isEmpty(cfg.milestoneLookupField default "")) and (not isEmpty(milestoneKey default ""))) (milestoneKey as String)
	else ((projKey default "") as String)
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report split key, milestone on the report, 2026-11-26)

// Expense line key: always <lineItemId>-<allocation key>, so a later split never changes an existing key
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (key description, 2026-11-17)
// Example: "<36-character GUID>-12345" (allocation key = allocations[].number, the SPP project id). Written to Emburse_Line_ID__c (Text 80, External ID, Unique).
// ASSUMPTION (open question Q-68): Emburse keeps the same lineItemId for the life of a line. A re-issued GUID would create a duplicate expense.
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (key description, 2026-11-17)
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (line key uses allocationId, Q-98, 2026-11-25)
// Developer decision 2026-11-25: the line key part is cfg.lineKeyField (allocationId, for example "65556_1"), unique per allocation, so one line split over
// two milestones of the same project gets two keys. Without lineKeyField the project key field is used as before.
fun lineKey(line, alloc, cfg) =
	(line.lineItemId default "") ++ "-" ++ ((if (isEmpty(cfg.lineKeyField default "")) projectKey(alloc, cfg) else (alloc[(cfg.lineKeyField default "") as String] default null)) default "")
// The field name is cast to String so the lookup also compiles when cfg has no lineKeyField (DW-KEY-01, 2026-11-27: static typing of a null key failed the build)
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (line key uses allocationId, Q-98, 2026-11-25)

// First 7 characters of an Emburse date string such as "2026-10-19 00:00:00:000" -> "2026-10"
fun period(dateText) = (dateText default "")[0 to 6]

// Report key. OPEN_ENDED: one report per employee + project. MONTHLY adds the month.
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (one Certinia report per Emburse report, 2026-11-24)
// PER_EMBURSE_REPORT (developer decision 2026-11-24): the key is the Emburse report id itself (for example PR0053897312), whatever projects or
// milestones its lines belong to; owner, project, month and currency do not enter the key. Without a report id the old OPEN_ENDED key is the fallback.
// Under PER_EMBURSE_REPORT the key is the Emburse report id. A report with lines of more than one project is split later, in ExpenseImport::prepare
// (mixed projects, developer decision 2026-11-25): the primary project keeps this bare id, each other project gets <report id>-<project key>.
fun reportKey(ownerId, projKey, expenseDate, currency, cfg, reportId = null) =
	if (((cfg.reportModel default "OPEN_ENDED") == "PER_EMBURSE_REPORT") and (not isEmpty(reportId default "")))
		(reportId as String)
	else legacyReportKey(ownerId, projKey, expenseDate, currency, cfg)

fun legacyReportKey(ownerId, projKey, expenseDate, currency, cfg) = do {
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (one Certinia report per Emburse report, 2026-11-24)
	var base = "EMB-" ++ (ownerId default "") ++ "-" ++ (projKey default "")
	var withPeriod = if ((cfg.reportModel default "OPEN_ENDED") == "MONTHLY") base ++ "-" ++ period(expenseDate) else base
	---
	if (cfg.includeCurrencyInKey default false) withPeriod ++ "-" ++ (currency default "") else withPeriod
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration
