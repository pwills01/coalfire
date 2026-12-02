%dw 2.0
output application/java
import try, orElse from dw::Runtime
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Import configuration object (vars.importCfg), built once per run from the properties in
 * <env>.config.yaml. The modules (ExpenseMap, ExpenseFilters, ExpenseImport, ...) read only this
 * object, so no field name or switch is hard-coded in a flow.
 */
var exportStatuses = ((p('emburse.importExportStatuses') splitBy ",") map trim($)) filter (not isEmpty($))
var allowedTypes = ((p('certinia_expense.allowedTypes') splitBy ",") map trim($)) filter (not isEmpty($))
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (confirmations 2026-11-17)
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (line statuses per run, 2026-11-26)
// Which Emburse line statuses are imported. Precedence: the request's lineStatuses (sent by the Salesforce console and scheduler from their settings) >
// emburse.manualImportLineStatuses for a manual run (blank = skip) > emburse.importLineStatuses (the default, also used by the scheduled run).
fun statusList(text) = ((((text default "") as String) splitBy ",") map trim($)) filter (not isEmpty($))
var requestStatuses = (vars.runReq.lineStatuses default []) as Array
var manualRun = (vars.runReq.trigger default "MANUAL_STANDARD") != "SCHEDULED"
var manualStatuses = statusList(p('emburse.manualImportLineStatuses'))
var importLineStatuses =
	if (not isEmpty(requestStatuses)) requestStatuses
	else if (manualRun and (not isEmpty(manualStatuses))) manualStatuses
	else statusList(p('emburse.importLineStatuses'))
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (line statuses per run, 2026-11-26)
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (currency allow-list, 2026-11-18)
// import.allowedCurrencies is optional: when the key is missing in an environment file the old list GBP,EUR,USD applies.
var allowedCurrencies = (((try(() -> p('import.allowedCurrencies')) orElse "GBP,EUR,USD") splitBy ",") map trim($)) filter (not isEmpty($))
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (currency allow-list, 2026-11-18)
var eltPersonIds = ((p('import.eltPersonIds') splitBy ",") map trim($)) filter (not isEmpty($))
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (confirmations 2026-11-17)
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report status list and eligibility switches, 2026-11-24)
// These keys are optional: a missing key falls back to the default shown, so an environment file that does not have them yet keeps working.
// emburse.reportStatuses: blank = no report status filter (every report is read). Default when the key is missing: blank (developer decision 2026-11-27, Q-109 closed).
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (default blank, 2026-11-27)
var reportStatuses = (((try(() -> p('emburse.reportStatuses')) orElse "") splitBy ",") map trim($)) filter (not isEmpty($))
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (default blank, 2026-11-27)
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (scan by submitDate and exportDate, G3, 2026-11-27)
// emburse.reportDateFilters: comma list of report date filters, one scan pass each (submitDate, exportDate). Missing key: the old single emburse.reportDateFilter.
// emburse.submitDateLookbackDays / emburse.exportDateLookbackDays: days each pass looks back (blank or missing key: the run's lookbackDays for
// submitDate, 7 for exportDate). The run's lookbackDays (Salesforce setting, 90) is the ceiling for both.
fun lookbackOf(key, fallback) = do {
	var text = trim(((try(() -> p(key)) orElse "") as String))
	---
	if (isEmpty(text)) fallback else (text as Number)
}
var reportDateFilters = ((((try(() -> p('emburse.reportDateFilters')) orElse (p('emburse.reportDateFilter') as String)) as String) splitBy ",") map trim($)) filter (not isEmpty($))
// emburse.ownerScanEnabled (missing key: true): a run narrowed to report owners asks Emburse for each owner's reports (ownerUniqueId) instead of
// reading every report of every day. Set "false" to go back to the day scan.
var ownerScan = ((try(() -> p('emburse.ownerScanEnabled')) orElse "true") as String) == "true"
var filterLookbacks = {
	submitDate: lookbackOf('emburse.submitDateLookbackDays', (vars.runReq.lookbackDays default 90) as Number),
	exportDate: lookbackOf('emburse.exportDateLookbackDays', 7)
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (scan by submitDate and exportDate, G3, 2026-11-27)
// The four exclusion switches default to false (client 2026-11-23: import all Approved lines regardless of other attributes).
fun switchOf(key) = ((try(() -> p(key)) orElse "false") as String) == "true"
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report status list and eligibility switches, 2026-11-24)
---
{
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (confirmations 2026-11-17)
	importLineStatuses: importLineStatuses,
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report status list and eligibility switches, 2026-11-24)
	reportStatuses: reportStatuses,
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (targeted run, 2026-11-24)
	// From the validated POST body (vars.runReq): a run by report id ignores the window and the report status filter; employee and project lists narrow the lines.
	reportIds: vars.runReq.reportIds default [],
	employeeIds: vars.runReq.employeeIds default [],
	projectKeys: vars.runReq.projectKeys default [],
	milestoneKeys: vars.runReq.milestoneKeys default [], // CRTN-234/245 2026-11-26
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (targeted run, 2026-11-24)
	requireExported: switchOf('import.requireExported'),
	excludePersonal: switchOf('import.excludePersonal'),
	excludeZeroAmount: switchOf('import.excludeZeroAmount'),
	excludeInternalCard: switchOf('import.excludeInternalCard'),
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report status list and eligibility switches, 2026-11-24)
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (ExpenseAdjust, 2026-11-25)
	// import.adjustments.enabled (default false: a known line is skipped as before); dateMode RUN_DATE (default) | ORIGINAL_DATE
	adjustments: {
		enabled: switchOf('import.adjustments.enabled'),
		dateMode: (try(() -> p('import.adjustments.dateMode')) orElse "RUN_DATE") as String
	},
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (ExpenseAdjust, 2026-11-25)
	currencyMode: p('import.currencyMode'),
	internalClientNumber: p('import.internalClientNumber'),
	eltPersonIds: eltPersonIds,
	holdMissingBillable: p('import.holdMissingBillable') as Boolean,
	mapNonReimbursable: p('import.mapNonReimbursable') as Boolean,
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (confirmations 2026-11-17)
	importLineStatus: p('emburse.importLineStatus'),
	exportStatuses: exportStatuses,
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (currency allow-list, 2026-11-18)
	currencies: allowedCurrencies,
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (currency allow-list, 2026-11-18)
	holdFirmPaidPersonal: p('import.holdFirmPaidPersonal') as Boolean,
	requireAssignment: p('import.requireAssignment') as Boolean,
	ownerFromResource: p('import.ownerFromResource') as Boolean, // CRTN-234/245 2026-12-01: owner = the Resource's Salesforce user
	allowedTypes: allowedTypes,
	allocationKeyField: p('emburse.allocationKeyField'),
	lineKeyField: p('emburse.lineKeyField'), // CRTN-234/245 2026-11-25 (Q-98)
	lineExternalIdField: p('certinia_expense.lineExternalIdField'),
	reportExternalIdField: p('certinia_expense.reportExternalIdField'),
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number, 2026-11-17)
	reportNumberField: p('certinia_expense.reportNumberField'),
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number, 2026-11-17)
	resourceKeyField: p('certinia_expense.resourceKeyField'),
	projectKeyField: p('certinia_expense.projectKeyField'),
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (milestone coding, 2026-11-25)
	milestoneKeyField: p('emburse.milestoneKeyField'),
	milestoneLookupField: p('certinia_expense.milestoneKeyField'),
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (milestone coding, 2026-11-25)
	objects: {
		milestone: p('certinia_expense.milestoneObject'),
		resource: p('certinia_expense.resourceObject'),
		project: p('certinia_expense.projectObject'),
		assignment: p('certinia_expense.assignmentObject'),
		expense: p('certinia_expense.expenseObject'),
		report: p('certinia_expense.reportObject')
	},
	reportModel: p('report.model'),
	includeCurrencyInKey: p('report.includeCurrencyInKey') as Boolean,
	recipe: p('import.recipe'),
	dateFilters: reportDateFilters, // CRTN-234/245 2026-11-27 (G3)
	filterLookbacks: filterLookbacks, // CRTN-234/245 2026-11-27 (G3): { submitDate: n, exportDate: n }
	ownerScan: ownerScan, // CRTN-234/245 2026-11-27 (Q-114)
	pageSize: p('emburse.pageSize') as Number,
	maxOffset: p('emburse.maxOffset') as Number,
	batchSize: p('import.batchSize') as Number
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration
