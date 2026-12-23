%dw 2.0
import take from dw::core::Arrays
import mergeWith from dw::core::Objects
import modules::ExpenseMap
import modules::ExpenseKeys // CRTN-234/245 2026-11-25: project key for the mixed-project split
import modules::ExpenseOutcomes
import modules::ExpenseSplit // CRTN-234/245 2026-11-24: original and reimbursement currency
import modules::ExpenseAdjust // CRTN-234/245 2026-11-25: amount corrections
import modules::ExpenseGaps // CRTN-234/245 2026-12-04: data-gap register
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Orchestration helpers for the Emburse -> Certinia expense import (prc-expense-import.xml).
 * Every function is pure so it can be tested without Mule. The flows only move data between
 * these functions and the system sub-flows.
 *
 * cfg (built from properties by dwl/prc-expense-import-config.dwl) carries the field names, the
 * report model and the write recipe, so nothing is hard-coded here.
 *
 * Outcome object: { lineKey, outcome, reason, dryRun? } with outcome one of
 * CREATED, UPDATED, SKIPPED_DUPLICATE, EXCLUDED, REJECTED, FAILED (see ExpenseOutcomes).
 */

// ---------------------------------------------------------------- scan window
// Dates to scan: today and the lookbackDays days before it, newest first, as yyyy-MM-dd
fun days(today, lookbackDays) =
	(0 to lookbackDays) map ((n) -> ((today as Date) - ("P$(n)D" as Period)) as String { format: "yyyy-MM-dd" })

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (scan by submitDate and exportDate, G3, 2026-11-27)
// One scan pass per date filter of emburse.reportDateFilters. Each filter has its own look-back (filterLookbacks, for example
// { submitDate: 90, exportDate: 7 }); the run's lookbackDays is the ceiling for every pass, so a narrow manual run narrows both.
// Owner scan (Q-114): when the request names report owners and ownerScan is on, there is one pass per owner and no day loop: Emburse is asked for
// that owner's reports (ownerUniqueId, no date) and the look-back is applied afterwards to each report's submitDate (see submittedWithin).
fun scanPasses(today, lookbackDays, dateFilters, filterLookbacks, ownerIds = [], ownerScan = false) =
	if (ownerScan and (not isEmpty(ownerIds default [])))
		(ownerIds map ((id) -> {
			filter: "ownerUniqueId",
			ownerId: id as String,
			lookbackDays: min([(((filterLookbacks default {}).submitDate) default lookbackDays) as Number, lookbackDays]),
			days: [""]
		}))
	else
		((dateFilters default ["submitDate"]) map ((f) -> {
			filter: f,
			days: days(today, min([(((filterLookbacks default {})[f as String]) default lookbackDays) as Number, lookbackDays]))
		}))

// Reports submitted within the look-back (ISO dates compare as text). A report without a submit date is kept: the line filters decide.
fun submittedWithin(reports, today, lookbackDays) = do {
	var cutoff = ((today as Date) - ("P$(lookbackDays)D" as Period)) as String { format: "yyyy-MM-dd" }
	---
	(reports default []) filter ((r) -> do {
		var d = ((r.submitDate default "") as String)
		---
		if (sizeOf(d) < 10) true else (d[0 to 9] >= cutoff)
	})
}

// Reports not read yet by an earlier pass or page: a report found by both filters is imported once.
fun unseenReports(reports, seenIds) = (reports default []) filter ((r) -> (not ((seenIds default []) contains r.reportId)))
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (scan by submitDate and exportDate, G3, 2026-11-27)

// Page offsets for one day, never above Emburse's cap: [0, pageSize, 2*pageSize, ...]
fun offsets(pageSize, maxOffset) = (0 to floor(maxOffset / pageSize)) map ($ * pageSize)

// ---------------------------------------------------------------- request validation
// body: the optional POST body ({ dryRun, lookbackDays }); defaults come from properties.
// NOTE: in DataWeave "not a or b" means "not (a or b)", so every "not" below is parenthesised.
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (request fields of the Salesforce trigger, 2026-11-24)
// Optional lists and the trigger sent by the Salesforce console and scheduler:
//   trigger      SCHEDULED | MANUAL_STANDARD | MANUAL_BY_REPORT (default: MANUAL_BY_REPORT when reportIds are given, else MANUAL_STANDARD)
//   requestedBy  Salesforce user id (letters and digits, up to 18). An id only, no name or e-mail
//   reportIds    1 to 20 Emburse report ids (for example PR0053897312), letters and digits; trimmed and upper-cased. Not blank = run by report
//   employeeIds, projectKeys   up to 50 values each (letters, digits, . _ -); narrow the run in DataWeave (see prepare)
fun listOk(raw, max, pattern) =
	(raw == null) or ((raw is Array) and (sizeOf(raw) <= max) and isEmpty(raw filter ((x) -> not ((x is String) and (trim(x) matches pattern)))))
fun cleanList(raw, toUpper = false) =
	if (raw is Array) (((raw filter ((x) -> x is String)) map ((x) -> if (toUpper) upper(trim(x)) else trim(x))) filter ((x) -> not isEmpty(x))) distinctBy ((x) -> x)
	else []
var triggers = ["SCHEDULED", "MANUAL_STANDARD", "MANUAL_BY_REPORT"]
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (non-hyphenated report ids, G6 of the Emburse API review, 2026-11-27)
// The Emburse spec wants report ids WITHOUT hyphens (for example PR0055766004). A hyphenated id typed by a user is normalised here.
fun dropHyphens(raw) = if (raw is Array) raw map ((x) -> if (x is String) (x replace "-" with "") else x) else raw
fun normalizeReportIds(raw) = (cleanList(dropHyphens(raw), true)) filter ((x) -> not isEmpty(x))
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (non-hyphenated report ids, G6 of the Emburse API review, 2026-11-27)

fun validateRequest(body, defaultDryRun, defaultLookbackDays) = do {
	var b = body default {}
	var dry = if (b.dryRun != null) b.dryRun else defaultDryRun
	var lookback = if (b.lookbackDays != null) b.lookbackDays else defaultLookbackDays
	var reportIds = normalizeReportIds(b.reportIds)
	var trigger = if (b.trigger != null) b.trigger else (if (isEmpty(reportIds)) "MANUAL_STANDARD" else "MANUAL_BY_REPORT")
	---
	{
		dryRun: dry,
		lookbackDays: lookback,
		trigger: trigger,
		requestedBy: b.requestedBy,
		reportIds: reportIds,
		employeeIds: cleanList(b.employeeIds),
		projectKeys: cleanList(b.projectKeys),
		milestoneKeys: cleanList(b.milestoneKeys), // CRTN-234/245 2026-11-26
		lineStatuses: cleanList(b.lineStatuses), // CRTN-234/245 2026-11-26: statuses to import in this run, blank = configured default
		invalid:
			if ((not (dry is Boolean))) "dryRun must be true or false"
			else if (((not (lookback is Number)) or (lookback < 0)) or (lookback > 120)) "lookbackDays must be a number from 0 to 120"
			else if (not listOk(dropHyphens(b.reportIds), 20, /^[A-Za-z0-9]{1,40}$/)) "reportIds must be a list of at most 20 Emburse report ids (letters and digits; hyphens are removed)"
			else if (not listOk(b.employeeIds, 50, /^[A-Za-z0-9._-]{1,40}$/)) "employeeIds must be a list of at most 50 values (letters, digits, . _ -)"
			else if (not listOk(b.projectKeys, 50, /^[A-Za-z0-9._-]{1,40}$/)) "projectKeys must be a list of at most 50 values (letters, digits, . _ -)"
			else if (not listOk(b.milestoneKeys, 50, /^[A-Za-z0-9._-]{1,40}$/)) "milestoneKeys must be a list of at most 50 values (letters, digits, . _ -)"
			else if (not listOk(b.lineStatuses, 10, /^[A-Za-z][A-Za-z -]{0,29}$/)) "lineStatuses must be a list of at most 10 status names (letters, blanks and hyphens)"
			else if (not (triggers contains trigger)) "trigger must be SCHEDULED, MANUAL_STANDARD or MANUAL_BY_REPORT"
			else if ((b.requestedBy != null) and (not ((b.requestedBy is String) and (b.requestedBy matches /^[A-Za-z0-9]{0,18}$/)))) "requestedBy must be a Salesforce user id (letters and digits, up to 18)"
			else null
	}
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (request fields of the Salesforce trigger, 2026-11-24)

// ---------------------------------------------------------------- run lock
// A lock older than ttlMinutes is stale (a run that died) and may be taken over
fun lockIsStale(lock, nowText, ttlMinutes) =
	(lock == null) or
	(((nowText as DateTime) as Number { unit: "seconds" }) - ((lock.at as DateTime) as Number { unit: "seconds" })) > (ttlMinutes * 60)

// ---------------------------------------------------------------- one page of reports
// Reports -> one entry per line (children of hotel lines included) with the report owner
fun flattenLines(reports): Array<Any> =
	(reports default []) flatMap (r) ->
		((r.lineItems default []) flatMap (l) ->
			(([l] ++ (l.children default [])) map (x) ->
				{ ownerId: (r.reportOwner.uniquePersonId default r.reportOwner.personUniqueId), reportId: r.reportId, reportName: r.reportName, line: x, // CRTN-234/245 2026-11-24: reportName added (report Name in Certinia)
				  ownerName: do { var n = trim(((r.reportOwner.firstName default "") as String) ++ " " ++ ((r.reportOwner.lastName default "") as String)) --- if (isEmpty(n)) null else n } })) // CRTN-234/245 2026-12-04: owner name for the data-gap register

// A report list entry holds only lineItemIds (Emburse, verified in QA): the process flow reads the
// lines per report from the line-items call and puts them on the report as lineItems, so flattenLines can read them.
// Only reports that list line ids are worth a call.
fun needsLines(report) = not isEmpty(report.lineItemIds default [])
fun withLines(report, lines) = report mergeWith { lineItems: (lines default []) }

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (line completeness, G1 of the Emburse API review, 2026-11-27)
// The line-items call answers one page at a time; the product spec describes pages of 10 with next and previous links. A report is COMPLETE when
// every id in its lineItemIds is among the lines received (children included). The process layer keeps asking for the next page until the report
// is complete, the page is empty, or emburse.lineItemsMaxPages is reached. An INCOMPLETE report is never imported: each of its ids gets
// REJECTED REPORT_LINES_INCOMPLETE, so the counts invariant still holds and nothing is lost silently. Next run retries it.
fun receivedLineIds(lines) = (lines default []) flatMap ((l) -> [(l.lineItemId default "") as String] ++ ((l.children default []) map ((c) -> (c.lineItemId default "") as String)))
fun missingLineIds(report, lines) = do {
	var got = receivedLineIds(lines)
	---
	(report.lineItemIds default []) filter ((id) -> not (got contains (id as String)))
}
fun linesComplete(report, lines) = isEmpty(missingLineIds(report, lines))
fun incompleteOutcomes(report) =
	(report.lineItemIds default []) map ((id) -> { lineKey: id as String, outcome: "REJECTED", reason: "REPORT_LINES_INCOMPLETE" })
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (line completeness, G1 of the Emburse API review, 2026-11-27)

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report status filter in DataWeave only, 2026-11-24)
// Report status filter. The Emburse report list is asked for the submitDate day only (no reportStatus parameter); the filter lives here.
// cfg.reportStatuses (emburse.reportStatuses): the reportStatus values whose lines are read, compared without regard to case.
// A BLANK list switches the filter off (every report is read). Emburse sets "Multiple Statuses" when a report's lines differ in status.
// Caution (QA observation): a report still in "Pending Approval" can already hold Approved lines; such a report is skipped while the list is
// "Approved,Multiple Statuses". Developer decision 2026-11-24: keep the default and filter lines by status (Approved) only.
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (OPEN DECISION Q-109, comment only, 2026-11-27)
// DECIDED 2026-11-27 (Q-109 closed): blank emburse.reportStatuses = every report of the window is read, and the line status decides.
// A populated list keeps only reports whose status is in it. Reports are not skipped by status by default.
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (OPEN DECISION Q-109, comment only, 2026-11-27)
fun statusOk(report, cfg) =
	// NOTE: "contains" is an infix function, so it is parenthesised against "or" (same precedence trap as "not a or b")
	isEmpty(cfg.reportStatuses default []) or
	((((cfg.reportStatuses default []) map lower($)) contains (lower((report.reportStatus default "") as String))))

// Reports whose lines are worth reading: the status filter passes and the report lists line ids
// Run by report id (cfg.reportIds not blank): the developer named the reports, so neither the status filter nor the lineItemIds test applies
// (the get-report call may not list lineItemIds; the line-items call that follows decides). Otherwise the status filter and needsLines apply.
fun byReport(cfg) = not isEmpty(cfg.reportIds default [])
fun reportsToRead(reports, cfg) =
	if (byReport(cfg)) (reports default [])
	else (reports default []) filter ((r) -> statusOk(r, cfg) and needsLines(r))
// Employee filter at report level: a report of another owner is not read (cheaper); lines are still filtered again in prepare

// How many reports the status filter dropped (for the run log)
fun reportsSkippedByStatus(reports, cfg) =
	if (byReport(cfg)) 0 else sizeOf((reports default []) filter ((r) -> not statusOk(r, cfg)))
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report status filter in DataWeave only, 2026-11-24)

// Filters and maps every line. holds = outcomes decided now, candidates = lines to look up in Certinia
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (mixed projects, 2026-11-25)
// PER_EMBURSE_REPORT only. One project: the key stays the Emburse report id. More than one: the lowest project key (the primary) keeps the bare id,
// every other project gets <report id>-<project key>, so each Certinia report holds one project. Report Name stays the Emburse reportName.
fun splitReportKey(c, projectsOfReport, cfg) = do {
	var projects = projectsOfReport[(c.reportNumber default "") as String] default []
	var sk = ExpenseKeys::splitKey(c.projectKey, c.milestoneKey, cfg) // CRTN-234/245 2026-11-26: project, or milestone when milestone coding is on
	---
	if (perEmburseReport(cfg) and (sizeOf(projects) > 1) and (not isEmpty(c.reportNumber default "")) and (sk != projects[0]))
		(c mergeWith { reportKey: (c.reportNumber as String) ++ "-" ++ sk })
	else c
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (mixed projects, 2026-11-25)

fun prepare(reports, cfg, crosswalk) = do {
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (targeted run filters, 2026-11-24)
	// cfg.employeeIds and cfg.projectKeys come from the POST body (manual run). They narrow the run in DataWeave; what they remove is counted as
	// EXCLUDED (EMPLOYEE_FILTER, PROJECT_FILTER), never dropped silently, so the counts invariant holds. Blank list = no filter.
	var allLines = flattenLines(reports) as Array<Object>
	var employeeOk = (x) -> isEmpty(cfg.employeeIds default []) or ((cfg.employeeIds default []) contains ((x.ownerId default "") as String))
	var lines = allLines filter ((x) -> employeeOk(x))
	var droppedByEmployee = (allLines filter ((x) -> not employeeOk(x))) map (x) -> { lineKey: x.line.lineItemId, outcome: "EXCLUDED", reason: "EMPLOYEE_FILTER" }
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (targeted run filters, 2026-11-24)
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number and report name, 2026-11-24)
	var processed = lines map (x) -> ExpenseMap::process(x.line, x.ownerId, cfg, crosswalk, x.reportId, x.reportName, x.ownerName)
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number and report name, 2026-11-24)
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (targeted run filters, 2026-11-24)
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (mixed projects, 2026-11-25)
	// Certinia keeps one Project per Expense Report and will not change it, so a report cannot hold lines of other projects (developer assumption 2026-11-25).
	// projectsOfReport = every project key of every allocation of the Emburse report (all lines, before any filter, so it does not change between runs).
	var projectsOfReport = (allLines groupBy ((x) -> (x.reportId default "") as String)) mapObject ((v, k) -> (k): ((flatten(v map ((x) -> ((x.line.allocations default []) map ((a) -> ExpenseKeys::splitKey(ExpenseKeys::projectKey(a, cfg), ExpenseKeys::milestoneKey(a, cfg), cfg))))) filter ((p) -> p != null)) map ((p) -> p as String)) distinctBy ((p) -> p) orderBy ((p) -> p))
	var allCandidates = flatten((processed filter ($.hold == null)) map ((p) -> p.candidates map ((c) -> splitReportKey(c, projectsOfReport, cfg)))) distinctBy $.lineKey
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (mixed projects, 2026-11-25)
	var projectOk = (c) -> isEmpty(cfg.projectKeys default []) or ((cfg.projectKeys default []) contains ((c.projectKey default "") as String))
	var droppedByProject = (allCandidates filter ((c) -> not projectOk(c))) map (c) -> { lineKey: c.lineKey, outcome: "EXCLUDED", reason: "PROJECT_FILTER" }
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (milestone filter, 2026-11-26)
	// cfg.milestoneKeys (request milestoneKeys = allocations[].allocationId): a line already dropped by the project filter is not counted twice.
	var milestoneOk = (c) -> isEmpty(cfg.milestoneKeys default []) or ((cfg.milestoneKeys default []) contains ((c.milestoneKey default "") as String))
	var droppedByMilestone = (allCandidates filter ((c) -> projectOk(c) and (not milestoneOk(c)))) map (c) -> { lineKey: c.lineKey, outcome: "EXCLUDED", reason: "MILESTONE_FILTER" }
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (milestone filter, 2026-11-26)
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (targeted run filters, 2026-11-24)
	---
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (allocation-level exclusions, update 2026-11-17)
	{
		holds: ((processed filter ($.hold != null)) map (p) -> { lineKey: p.lineItemId, outcome: p.hold.outcome, reason: p.hold.reason })
			++ flatten((processed filter ($.hold == null)) map ((p) -> p.allocationHolds default []))
			// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (targeted run filters, 2026-11-24)
			++ droppedByEmployee ++ droppedByProject ++ droppedByMilestone,
			// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (targeted run filters, 2026-11-24)
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (allocation-level exclusions, update 2026-11-17)
		candidates: allCandidates filter ((c) -> projectOk(c) and milestoneOk(c))
	}
}

// Lines already in Certinia (by line key) are skipped, not written again
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (ExpenseAdjust, 2026-11-25)
// cfg.adjustments.enabled: a known key whose amount or currency changed in Emburse gets an offset line plus a new line (see ExpenseAdjust);
// off = the old behaviour (a known key is always skipped).
fun splitDuplicates(candidates, existing, cfg, today = now()) =
	if (ExpenseAdjust::enabled(cfg)) ExpenseAdjust::plan(candidates, existing, cfg, today)
	else do {
		var known = (existing default []) map ((e) -> e[cfg.lineExternalIdField] as String)
		---
		{
			duplicates: (candidates filter (known contains $.lineKey)) map (c) -> { lineKey: c.lineKey, outcome: "SKIPPED_DUPLICATE", reason: null },
			remaining: candidates filter (not (known contains $.lineKey))
		}
	}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (ExpenseAdjust, 2026-11-25)

// ---------------------------------------------------------------- state fields per write recipe
// APPROVED_ON_INSERT: records are created already Approved, Submitted and Included in Financials (story AC1)
// DRAFT: no state fields (the report is approved by another step). More recipes can be added after the sandbox spikes.
// REOPEN_ADD_REAPPROVE (2026-11-24): no state fields here either; the unlock and re-lock header updates carry them (see reopenPlan, relockRecords).
fun stateFields(cfg) =
	if ((cfg.recipe default "APPROVED_ON_INSERT") == "APPROVED_ON_INSERT")
		{ pse__Status__c: "Approved", pse__Submitted__c: true, pse__Approved__c: true, pse__Include_In_Financials__c: true }
	else {}

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (batch 2b, 2026-11-24: reopen, add lines, re-approve)
// Recipe REOPEN_ADD_REAPPROVE. An approved Certinia expense report cannot take new lines, so for a report that already exists and is locked:
//   1. verify it is not invoiced (report or any line invoiced / on a billing event item); if it is, its lines are REJECTED REPORT_LOCKED
//   2. unlock the report header in ONE update: Status Draft, Submitted false, Approved false, Include In Financials false
//   3. upsert the report (new reports are created as Draft) and then the lines
//   4. re-lock EVERY report of the page in one update: Status Approved, Submitted true, Approved true, Include In Financials true (always runs)
// Needs Certinia Permission Control for the integration user (Expense Entry, Expense Ops Edit, or Expense Admin Edit).
fun isReopen(cfg) = (cfg.recipe default "") == "REOPEN_ADD_REAPPROVE"
var unlockFields = { pse__Status__c: "Draft", pse__Submitted__c: false, pse__Approved__c: false, pse__Include_In_Financials__c: false }
var lockFields = { pse__Status__c: "Approved", pse__Submitted__c: true, pse__Approved__c: true, pse__Include_In_Financials__c: true }

// existing: the Certinia reports found for this page's report keys (Id, key field, Status, Submitted, Approved, Include In Financials, Invoiced)
// invoicedLines: lines of those reports that are invoiced or on a billing event item (pse__Expense_Report__c = report Id)
// Result: { ready (lines still to write), rejected (REPORT_LOCKED), reopen (header updates that unlock the locked reports) }
fun reopenPlan(ready, existing, invoicedLines, cfg) = do {
	var keyField = cfg.reportExternalIdField
	var keys = (ready map $.reportKey) distinctBy $
	var found = (existing default []) filter (keys contains $[keyField])
	var billedIds = (invoicedLines default []) map $.pse__Expense_Report__c
	var blockedKeys = (found filter ((e) -> (e.pse__Invoiced__c default false) or (billedIds contains e.Id))) map $[keyField]
	var locked = found filter ((e) -> (not (blockedKeys contains e[keyField])) and
		((e.pse__Approved__c default false) or (e.pse__Include_In_Financials__c default false) or ((e.pse__Status__c default "") == "Approved")))
	---
	{
		ready: ready filter (not (blockedKeys contains $.reportKey)),
		rejected: (ready filter (blockedKeys contains $.reportKey)) map (r) -> { lineKey: r.lineKey, outcome: "REJECTED", reason: "REPORT_LOCKED" },
		reopen: locked map (e) -> ({ (keyField): e[keyField] } ++ unlockFields)
	}
}

// After the unlock call: lines of a report whose unlock failed are REJECTED REPORT_LOCKED and not written.
fun afterUnlock(ready, unlockResults) = do {
	var failed = ((unlockResults default []) filter (not ($.successful default false))) map $.key
	---
	{
		ready: ready filter (not (failed contains $.reportKey)),
		rejected: (ready filter (failed contains $.reportKey)) map (r) -> { lineKey: r.lineKey, outcome: "REJECTED", reason: "REPORT_LOCKED" }
	}
}

// Header updates that approve every report of the page again (new ones too). Only reports whose upsert worked.
fun relockRecords(ready, reportResults, cfg) = do {
	var okKeys = ((reportResults default []) filter ($.successful default false)) map $.key
	---
	((ready map $.reportKey) distinctBy $ filter (okKeys contains $)) map (k) -> ({ (cfg.reportExternalIdField): k } ++ lockFields)
}

// If a re-lock failed, the report is left in Draft: every line of that report is reported FAILED REPORT_LEFT_DRAFT instead of its write outcome
// (a replacement, not an addition, so the counts invariant still holds). A person must approve the report in Certinia.
fun markLeftDraft(outcomes, ready, relockResults) = do {
	var failedKeys = ((relockResults default []) filter (not ($.successful default false))) map $.key
	var lineKeys = (ready filter (failedKeys contains $.reportKey)) map $.lineKey
	---
	outcomes map (o) -> if (lineKeys contains o.lineKey) (o mergeWith { outcome: "FAILED", reason: "REPORT_LEFT_DRAFT" }) else o
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (batch 2b)

// start - CRTN-265/246 - Sudarshan -  Emburse - Certinia Integration (Salesforce Id allocation keys, 2026-12-11)
// ---------------------------------------------------------------- allocation key mode
// The project feed now sends the Salesforce Milestone Id as allocationNumber, so Emburse returns allocations[].number = <Milestone Id> and
// allocations[].allocationId = <Milestone Id>_<Account Id>. certinia_expense.allocationKeyMode decides how a line is matched:
//   LEGACY        old behaviour: the key is a project number (Legacy_Project_Id__c) and allocationId an External_Allocation_ID__c value.
//   MILESTONE_ID  the key must be a Salesforce Id: the Milestone is read by Id and the Project is taken from it. A key that is no Id is rejected
//                 as MILESTONE_KEY_INVALID (never sent to Salesforce, so a bad key cannot fail the whole run).
//   AUTO          a key that looks like a Salesforce Id goes the MILESTONE_ID way, any other key goes the LEGACY way.
// A missing mode (old config, tests) means LEGACY.
fun keyMode(cfg) = upper((cfg.allocationKeyMode default "LEGACY") as String)

// "<Id>" or "<Id>_<Id>" (15 or 18 characters each, at least one letter in the first Id) -> the first Id, else null
fun idOf(value) = do {
	var m = ((value default "") as String) match /^([A-Za-z0-9]{15}(?:[A-Za-z0-9]{3})?)(?:_[A-Za-z0-9]{15}(?:[A-Za-z0-9]{3})?)?$/
	---
	if (not isEmpty(m) and (m[1] matches /.*[A-Za-z].*/)) m[1] else null
}

// The Milestone Id a line is matched with: allocations[].number first (projectKey), then allocations[].allocationId (milestoneKey). null = LEGACY path.
fun milestoneIdOf(c, cfg) = do {
	var mode = keyMode(cfg)
	var fromNumber = idOf(c.projectKey)
	var fromAllocationId = idOf(c.milestoneKey)
	---
	if (mode == "LEGACY") null
	else if (fromNumber != null) fromNumber
	else fromAllocationId
}

// MILESTONE_ID mode and the line has no usable Id
fun keyInvalid(c, cfg) = (keyMode(cfg) == "MILESTONE_ID") and (milestoneIdOf(c, cfg) == null)

// Keys for the Milestone-by-Id query, the legacy Project query and the Project-by-Id query
fun milestoneIdKeys(lines, cfg) = ((lines default []) map ((c) -> milestoneIdOf(c, cfg))) filter ((k) -> k != null) distinctBy ((k) -> k)
fun legacyProjectKeys(lines, cfg) = (((lines default []) filter ((c) -> (milestoneIdOf(c, cfg) == null) and not keyInvalid(c, cfg))) map ((c) -> c.projectKey)) filter ((k) -> not isEmpty(k default "")) distinctBy ((k) -> k)
fun milestoneProjectIds(milestones) = (((milestones default []) map ((m) -> m.pse__Project__c)) filter ((k) -> not isEmpty(k default ""))) distinctBy ((k) -> k)

// An Id given as 15 characters matches the 18 character Id Salesforce returns (the first 15 characters are the same)
fun sameId(a, b) = (not isEmpty(a default "")) and (not isEmpty(b default "")) and (((a as String)[0 to 14]) == ((b as String)[0 to 14]))
// end - CRTN-265/246 - Sudarshan -  Emburse - Certinia Integration (Salesforce Id allocation keys, 2026-12-11)

// ---------------------------------------------------------------- resolve Resource and Project
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (legacy person map, FQ-80, 2026-12-23)
// legacyMap (default {}) is vars.legacyPersonMap built by sys-certinia-get-legacy-person-map-subflow from Emburse_Legacy_Person_Map__mdt.
// legacyMap.byLegacyId is { <Emburse personUniqueId already on file> : <Contact.Employee_ID__c> }: a resourceKey found there is the resource's
// legacy Emburse identity, translated to its current Employee_ID__c before the Certinia lookup. A resourceKey not in the map is used as-is
// (a new resource, or one whose Emburse identity already equals its Employee_ID__c).
fun resolvedResourceKey(resourceKey, legacyMap) = ((legacyMap default {}).byLegacyId default {})[(resourceKey default "") as String] default resourceKey

// Resource keys to query Certinia with: every remaining candidate's resourceKey, translated through the legacy person map, deduplicated.
fun resourceLookupKeys(remaining, legacyMap) = ((remaining default []) map ((c) -> resolvedResourceKey(c.resourceKey, legacyMap))) distinctBy ((k) -> k)
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (legacy person map, FQ-80, 2026-12-23)

// CRTN-265/246 2026-12-11: milestones (default none) are the Milestones read by Id for the lines whose key is a Salesforce Id; the Project of such a line
// is the Project of its Milestone. A line with another key is resolved by project number as before.
fun resolveOne(c, resources, projects, cfg, milestones = [], legacyMap = {}) = do {
	var res = (resources filter ($[cfg.resourceKeyField] == resolvedResourceKey(c.resourceKey, legacyMap)))[0]
	var mid = milestoneIdOf(c, cfg)
	var ms = if (mid == null) null else ((milestones default []) filter ((m) -> sameId(m.Id, mid)))[0]
	var proj =
		if (keyInvalid(c, cfg)) null
		else if (mid != null) (if (ms == null) null else (projects filter ((p) -> p.Id == ms.pse__Project__c))[0])
		else (projects filter ($[cfg.projectKeyField] == c.projectKey))[0]
	var why =
		if (res == null) "RESOURCE_NOT_FOUND"
		else if (not (res.pse__Is_Resource_Active__c default false)) "RESOURCE_INACTIVE"
		// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (owner from the Resource's Salesforce user, 2026-12-01)
		else if ((cfg.ownerFromResource default false) and isEmpty(res.pse__Salesforce_User__c default "")) "SALESFORCE_USER_NOT_FOUND"
		else if ((cfg.ownerFromResource default false) and (not (res.pse__Salesforce_User__r.IsActive default false))) "SALESFORCE_USER_INACTIVE"
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (owner from the Resource's Salesforce user, 2026-12-01)
		// start - CRTN-265/246 - Sudarshan -  Emburse - Certinia Integration (Salesforce Id allocation keys, 2026-12-11)
		else if (keyInvalid(c, cfg)) "MILESTONE_KEY_INVALID"
		else if ((mid != null) and (ms == null)) "MILESTONE_NOT_FOUND"
		else if ((mid != null) and (ms.pse__Closed_for_Expense_Entry__c default false)) "MILESTONE_CLOSED"
		// end - CRTN-265/246 - Sudarshan -  Emburse - Certinia Integration (Salesforce Id allocation keys, 2026-12-11)
		else if (proj == null) "PROJECT_NOT_FOUND"
		else if (not (proj.pse__Is_Active__c default false)) "PROJECT_INACTIVE"
		else if (proj.pse__Closed_for_Expense_Entry__c default false) "PROJECT_CLOSED"
		else null
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (what was missing, in the run record, 2026-12-01)
	// The value that was not found in Salesforce goes on the outcome as detail (shown in the run record's exceptions): the Emburse key and the
	// Salesforce field it was matched on, and the Contact or User id when one was found. Ids only, no names.
	var detail =
		if (why == "RESOURCE_NOT_FOUND") "No Resource (Contact) has " ++ cfg.resourceKeyField ++ " = " ++ ((c.resourceKey default "") as String)
		else if (why == "RESOURCE_INACTIVE") "Resource " ++ ((res.Id default "") as String) ++ " (" ++ cfg.resourceKeyField ++ " " ++ ((c.resourceKey default "") as String) ++ ") is not active"
		else if (why == "SALESFORCE_USER_NOT_FOUND") "Resource " ++ ((res.Id default "") as String) ++ " (" ++ cfg.resourceKeyField ++ " " ++ ((c.resourceKey default "") as String) ++ ") has no Salesforce User linked (pse__Salesforce_User__c is empty)"
		else if (why == "SALESFORCE_USER_INACTIVE") "Salesforce User " ++ ((res.pse__Salesforce_User__c default "") as String) ++ " linked to Resource " ++ ((res.Id default "") as String) ++ " is inactive"
		// start - CRTN-265/246 - Sudarshan -  Emburse - Certinia Integration (Salesforce Id allocation keys, 2026-12-11)
		else if (why == "MILESTONE_KEY_INVALID") "The allocation key is not a Salesforce Id (allocationKeyMode MILESTONE_ID): " ++ ((c.projectKey default c.milestoneKey default "") as String)
		else if (why == "MILESTONE_NOT_FOUND") "No Milestone has the Id " ++ ((mid default "") as String)
		else if (why == "MILESTONE_CLOSED") "Milestone " ++ ((ms.Id default "") as String) ++ " is closed for expense entry"
		else if ((why == "PROJECT_NOT_FOUND") and (mid != null)) "Milestone " ++ ((ms.Id default "") as String) ++ " has Project " ++ ((ms.pse__Project__c default "") as String) ++ ", which was not found"
		// end - CRTN-265/246 - Sudarshan -  Emburse - Certinia Integration (Salesforce Id allocation keys, 2026-12-11)
		else if (why == "PROJECT_NOT_FOUND") "No Project has " ++ cfg.projectKeyField ++ " = " ++ ((c.projectKey default "") as String)
		else if (why != null) "Project " ++ ((proj.Id default "") as String) ++ " (" ++ cfg.projectKeyField ++ " " ++ ((c.projectKey default "") as String) ++ ")"
		else null
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (what was missing, in the run record, 2026-12-01)
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (data-gap register, 2026-12-04)
	// gap: the entry the register is built from (ExpenseGaps::build); cleared: the gap keys whose lookup worked for this line, so Salesforce can
	// auto-resolve them. Each lookup is judged on its own, not on the first failing check.
	// CRTN-265/246 2026-12-12: key of a project gap: the Milestone Id for a line keyed by a Salesforce Id, the project number otherwise
	var projectGapKey = if (mid != null) (mid as String) else ((c.projectKey default "") as String)
	var gap =
		if (why == "RESOURCE_NOT_FOUND" or why == "RESOURCE_INACTIVE" or why == "SALESFORCE_USER_NOT_FOUND") ExpenseGaps::entry(why, c.resourceKey, c.resourceName, res.Id, c)
		else if (why == "SALESFORCE_USER_INACTIVE") ExpenseGaps::entry(why, c.resourceKey, c.resourceName, res.pse__Salesforce_User__c, c)
		// start - CRTN-265/246 - Sudarshan -  Emburse - Certinia Integration (gaps are about the revenue milestone, 2026-12-12)
		// The Emburse allocation is a revenue milestone: a line keyed by a Salesforce Id is a gap of that Milestone (key = its Id), not of a Project.
		else if (why == "MILESTONE_KEY_INVALID") ExpenseGaps::entry(why, ((c.projectKey default c.milestoneKey default "") as String), null, null, c)
		else if (why == "MILESTONE_NOT_FOUND" or why == "MILESTONE_CLOSED") ExpenseGaps::entry(why, ((mid default "") as String), ms.Name, ms.Id, c)
		// end - CRTN-265/246 - Sudarshan -  Emburse - Certinia Integration (gaps are about the revenue milestone, 2026-12-12)
		else if (why == "PROJECT_NOT_FOUND") ExpenseGaps::entry(why, projectGapKey, ms.Name, ms.Id, c)
		else null
	var resActive = (res != null) and (res.pse__Is_Resource_Active__c default false)
	var userChecked = resActive and (cfg.ownerFromResource default false)
	var cleared =
		(if (res != null) ExpenseGaps::clearedFor(["RESOURCE_NOT_FOUND"], c.resourceKey) else []) ++
		(if (resActive) ExpenseGaps::clearedFor(["RESOURCE_INACTIVE"], c.resourceKey) else []) ++
		(if (userChecked and (not isEmpty(res.pse__Salesforce_User__c default ""))) ExpenseGaps::clearedFor(["SALESFORCE_USER_NOT_FOUND"], c.resourceKey) else []) ++
		(if (userChecked and (res.pse__Salesforce_User__r.IsActive default false)) ExpenseGaps::clearedFor(["SALESFORCE_USER_INACTIVE"], c.resourceKey) else []) ++
		// start - CRTN-265/246 - Sudarshan -  Emburse - Certinia Integration (gaps are about the revenue milestone, 2026-12-12)
		// A Milestone that was found is no longer "not found"; one that is open is no longer "closed". A bad key is not cleared (the key is the bad text).
		(if ((mid != null) and (ms != null)) ExpenseGaps::clearedFor(["MILESTONE_NOT_FOUND"], mid as String) else []) ++
		(if ((mid != null) and (ms != null) and not (ms.pse__Closed_for_Expense_Entry__c default false)) ExpenseGaps::clearedFor(["MILESTONE_CLOSED"], mid as String) else []) ++
		// end - CRTN-265/246 - Sudarshan -  Emburse - Certinia Integration (gaps are about the revenue milestone, 2026-12-12)
		(if (proj != null) ExpenseGaps::clearedFor(["PROJECT_NOT_FOUND"], projectGapKey) else [])
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (data-gap register, 2026-12-04)
	---
	if (why != null)
		{ lineKey: c.lineKey, outcome: "REJECTED", reason: why, detail: detail, gap: gap, cleared: cleared, ready: null } // CRTN-234/245 2026-12-01: detail; 2026-12-04: gap, cleared
	else
		{
			lineKey: c.lineKey,
			cleared: cleared, // CRTN-234/245 2026-12-04: data-gap register
			outcome: null,
			reason: null,
			ready: {
				lineKey: c.lineKey,
				reportKey: c.reportKey,
				// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number, 2026-11-17)
				reportNumber: c.reportNumber default null,
				// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number, 2026-11-17)
				reportName: c.reportName default null, // CRTN-234/245 2026-11-24: Emburse reportName, becomes the Certinia report Name
				projectKey: c.projectKey default null, // CRTN-234/245 2026-12-03: last part of the Certinia report Name (<PR number>-<report name>-<project key>)
				reimbursementCurrency: c.reimbursementCurrency default null, // CRTN-234/245 2026-11-24: report header currency in ORIGINAL_AND_REIMBURSEMENT mode
				// CRTN-234/245 2026-12-01: OwnerId = the Resource's Salesforce user when cfg.ownerFromResource (the line's expense and, below, its report)
				// CRTN-265/246 2026-12-11: a line matched by Milestone Id also gets the Milestone (resolveMilestones leaves it as it is)
				record: (c.record default {}) ++ { pse__Resource__c: res.Id, pse__Project__c: proj.Id } ++ (if (ms != null) { pse__Milestone__c: ms.Id } else {}) ++ (if (cfg.ownerFromResource default false) { OwnerId: res.pse__Salesforce_User__c } else {}),
				ownerId: if (cfg.ownerFromResource default false) res.pse__Salesforce_User__c else null,
				resourceId: res.Id,
				resourceKey: c.resourceKey, // CRTN-234/245 2026-12-04: for the data-gap register (assignment and milestone gaps)
				resourceName: c.resourceName,
				projectId: proj.Id,
				milestoneKey: c.milestoneKey default null, // CRTN-234/245 2026-11-25: resolved to pse__Milestone__c by resolveMilestones
				// CRTN-265/246 2026-12-11: set when the line was matched by Milestone Id (the Milestone is known, resolveMilestones skips it)
				(milestoneId: ms.Id) if (ms != null),
				(milestoneResolved: true) if (ms != null)
			}
		}
}

fun resolveAll(remaining, resources, projects, cfg, milestones = [], legacyMap = {}) = do {
	var all = remaining map (c) -> resolveOne(c, resources, projects, cfg, milestones, legacyMap)
	---
	{
		rejected: (all filter ($.ready == null)) map (r) -> ({ lineKey: r.lineKey, outcome: r.outcome, reason: r.reason, detail: r.detail } ++ (if (r.gap == null) {} else { gap: r.gap })), // CRTN-234/245 2026-12-01: detail; 2026-12-04: gap
		ready: (all filter ($.ready != null)) map ((r) -> r.ready),
		cleared: flatten(all map ((r) -> r.cleared default [])) // CRTN-234/245 2026-12-04: gap keys whose lookup worked (duplicates are removed when the report is built)
	}
}

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (milestone coding, 2026-11-25)
// ---------------------------------------------------------------- Milestone
// Developer decision 2026-11-25: allocations[].allocationId is the milestone id, allocations[].number the project (SPP) number.
// cfg.milestoneLookupField is the Certinia Milestone field that holds the Emburse milestone id. BLANK = milestone coding is off: nothing is
// looked up and nothing is written (the Certinia field is not confirmed yet, Q-97). When set, a line with a milestone key is matched to the
// Milestone; not found, other project, or closed for expense entry rejects the line. A line with no milestone key keeps the Project only.
// Runs after resolveAll (the Project is known) and before the Assignment step.
fun milestoneCoding(cfg) = not isEmpty(cfg.milestoneLookupField default "")

fun resolveMilestones(ready, milestones, cfg) = do {
	var all = ready map (r) -> do {
		// CRTN-265/246 2026-12-11: a line matched by Milestone Id is already resolved (and checked for closed and project) in resolveOne
		var key = if (r.milestoneResolved default false) "" else ((r.milestoneKey default "") as String)
		var m = (milestones default []) filter ((x) -> (x[cfg.milestoneLookupField] default "") == key)
		var hit = if (isEmpty(key)) null else m[0] // CRTN-265/246 2026-12-11: no key = no hit (a Milestone with an empty field must not match an empty key)
		var why =
			if (isEmpty(key)) null
			else if (hit == null) "MILESTONE_NOT_FOUND"
			else if (hit.pse__Project__c != r.projectId) "MILESTONE_PROJECT_MISMATCH"
			else if (hit.pse__Closed_for_Expense_Entry__c default false) "MILESTONE_CLOSED"
			else null
		// CRTN-234/245 2026-12-04: only MILESTONE_NOT_FOUND is a data gap (key project:milestone); a mismatch or a closed milestone is not
		var gapKeyText = ((r.projectKey default "") as String) ++ ":" ++ key
		---
		if (why != null) { line: null, reject: { lineKey: r.lineKey, outcome: "REJECTED", reason: why } ++ (if (why == "MILESTONE_NOT_FOUND") { gap: ExpenseGaps::entry("MILESTONE_NOT_FOUND", gapKeyText, null, null, r) } else {}), cleared: [] }
		else if (hit == null) { line: r, reject: null, cleared: [] }
		else { line: (r mergeWith { milestoneId: hit.Id, record: (r.record default {}) ++ { pse__Milestone__c: hit.Id } }), reject: null, cleared: ExpenseGaps::clearedFor(["MILESTONE_NOT_FOUND"], gapKeyText) }
	}
	---
	if (not milestoneCoding(cfg))
		{ ready: ready, rejected: [], cleared: [] }
	else
		{
			ready: (all filter ($.line != null)) map ((x) -> x.line),
			rejected: (all filter ($.reject != null)) map ((x) -> x.reject),
			cleared: flatten(all map ((x) -> x.cleared default [])) // CRTN-234/245 2026-12-04: data-gap register
		}
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (milestone coding, 2026-11-25)

// ---------------------------------------------------------------- Assignment
// Every current project requires an active Assignment for the Resource (Certinia rule
// Project_Requires_Exp_Report_Assignment, all projects have Allow Expenses Without Assignment = false).
// With cfg.requireAssignment the matching Assignment (same Resource and Project, not Closed, not closed
// for expense entry) is put on the report and on every expense; with none found the line is rejected.
fun attachAssignments(ready, assignments, cfg) = do {
	var all = ready map (r) -> do {
		var a = ((assignments default []) filter ((x) ->
			(x.pse__Resource__c == r.resourceId) and (x.pse__Project__c == r.projectId)
			and ((x.pse__Status__c default "") != "Closed")
			and (not (x.pse__Closed_for_Expense_Entry__c default false))))[0]
		---
		if (not (cfg.requireAssignment default false))
			{ line: r, reject: null }
		else if (a == null)
			// CRTN-234/245 2026-12-04: gap = the Resource has no usable Assignment on the Project (key resource:project)
			{ line: null, reject: { lineKey: r.lineKey, outcome: "REJECTED", reason: "ASSIGNMENT_REQUIRED_NOT_FOUND", gap: ExpenseGaps::entry("ASSIGNMENT_REQUIRED_NOT_FOUND", ((r.resourceKey default "") as String) ++ ":" ++ ((r.projectKey default "") as String), r.resourceName, r.resourceId, r) }, cleared: [] }
		else
			// mergeWith replaces the existing "record" key; "r ++ { record: ... }" would keep BOTH keys and read the old one
			{ line: (r mergeWith { assignmentId: a.Id, record: (r.record default {}) ++ { pse__Assignment__c: a.Id } }), reject: null, cleared: ExpenseGaps::clearedFor(["ASSIGNMENT_REQUIRED_NOT_FOUND"], ((r.resourceKey default "") as String) ++ ":" ++ ((r.projectKey default "") as String)) }
	}
	---
	{
		ready: (all filter ($.line != null)) map ((x) -> x.line),
		rejected: (all filter ($.reject != null)) map ((x) -> x.reject),
		cleared: flatten(all map ((x) -> x.cleared default [])) // CRTN-234/245 2026-12-04: data-gap register
	}
}

// ---------------------------------------------------------------- Certinia records
// One Expense Report per report key (open-ended: employee + project; monthly adds the month).
// Billable is sent only as true (Certinia: an expense may be billable only if its report is) and never
// sent as false, so a later run with only non-billable lines cannot switch an existing report off.
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (one Certinia report per Emburse report, 2026-11-24)
// report.model=PER_EMBURSE_REPORT: the report key is the Emburse report id (plus the project key for a split report, see splitReportKey) and the
// report Name is <report number>-<report name>-<project key> (see reportDisplayName, clipped to 80; the key when nothing is known).
// Every report carries one Project and Assignment (reportProject, Q-95); each Expense keeps its own. Older models keep Name = key.
fun perEmburseReport(cfg) = (cfg.reportModel default "OPEN_ENDED") == "PER_EMBURSE_REPORT"
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (one Certinia report per Emburse report, 2026-11-24)
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report Name = PR number, report name, project key, 2026-12-03)
// PER_EMBURSE_REPORT: Name = <Emburse report number>-<Emburse report name>-<project key>, for example PR2222-Chicago Kinetic Workshop-91924.
// Certinia holds one Project per report, so a report split by project (see splitReportKey) gets one Name per project. Name is 80 characters:
// the report name is the part that is clipped, the PR number and the project key are always kept. A missing part is left out (no double
// hyphen); when nothing is known the report key is the Name. Other report models keep Name = report key.
fun reportDisplayName(r, cfg) = do {
	var pr = ((r.reportNumber default "") as String)
	var pk = ((r.projectKey default "") as String)
	var fixed = (if (isEmpty(pr)) 0 else (sizeOf(pr) + 1)) + (if (isEmpty(pk)) 0 else (sizeOf(pk) + 1))
	var nm = ExpenseMap::clip(ExpenseMap::clean(r.reportName default ""), (if ((80 - fixed) > 0) (80 - fixed) else 0))
	var parts = [pr, nm, pk] filter ((p) -> not isEmpty(p))
	---
	if ((not perEmburseReport(cfg)) or isEmpty(parts)) ExpenseMap::clip(r.reportKey as String, 80)
	else ExpenseMap::clip(parts joinBy "-", 80)
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report Name = PR number, report name, project key, 2026-12-03)
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report Project, Q-95, 2026-11-25)
// Certinia refuses an Expense Report with no Project and refuses a change of Project once set. So every report carries a Project (and its
// Assignment): the one it already has in Certinia (existing = the reports found by key, with pse__Project__c and pse__Assignment__c), else the
// Project and Assignment of its first line (lowest line key, so the choice is stable). Each expense keeps its own Project and Assignment.
fun reportProject(ready, reportKey, existing, cfg) = do {
	var ex = ((existing default []) filter ((e) -> e[cfg.reportExternalIdField] == reportKey))[0]
	var first = ((ready filter ((x) -> x.reportKey == reportKey)) orderBy ((x) -> x.lineKey))[0]
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (Milestone on the report, 2026-11-26)
	// The Milestone is kept on the report: Certinia copies it to every expense and resets an expense's Milestone to the report's when the report is approved.
	var ms = if (ex.pse__Milestone__c != null) ex.pse__Milestone__c else first.milestoneId
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (Milestone on the report, 2026-11-26)
	---
	if (ex.pse__Project__c != null) { project: ex.pse__Project__c, assignment: ex.pse__Assignment__c, milestone: ms }
	else { project: first.projectId, assignment: first.assignmentId, milestone: ms }
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report Project, Q-95, 2026-11-25)
fun reportRecords(ready, cfg, existing = []) =
	(ready distinctBy $.reportKey) map (r) -> do {
		var rp = reportProject(ready, r.reportKey, existing, cfg)
		var anyBillable = not isEmpty(ready filter ((x) -> (x.reportKey == r.reportKey) and (x.record.pse__Billable__c default false)))
		---
		{
			(cfg.reportExternalIdField): r.reportKey,
			// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (one Certinia report per Emburse report, 2026-11-24)
			Name: reportDisplayName(r, cfg), // CRTN-234/245 2026-12-03: <PR number>-<report name>-<project key>
			pse__Resource__c: r.resourceId,
			(OwnerId: r.ownerId) if (not isEmpty(r.ownerId default "")), // CRTN-234/245 2026-12-01: report owned by the employee's Salesforce user
			// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (original and reimbursement currency, 2026-11-24)
			// ORIGINAL_AND_REIMBURSEMENT: the header holds only the reimbursement currency (lines may be in other currencies); the total is rolled up by Certinia and is NOT written.
			(CurrencyIsoCode: r.reimbursementCurrency) if (ExpenseSplit::isBoth(cfg) and (not isEmpty(r.reimbursementCurrency default ""))),
			(pse__Reimbursement_Currency__c: r.reimbursementCurrency) if (ExpenseSplit::isBoth(cfg) and (not isEmpty(r.reimbursementCurrency default ""))),
			// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (original and reimbursement currency, 2026-11-24)
			(pse__Project__c: rp.project) if (rp.project != null), // CRTN-234/245 2026-11-25 (Q-95): always set, see reportProject
			(pse__Assignment__c: rp.assignment) if (rp.assignment != null),
			(pse__Milestone__c: rp.milestone) if (rp.milestone != null), // CRTN-234/245 2026-11-26: Milestone lives on the report
			// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (one Certinia report per Emburse report, 2026-11-24)
			(pse__Billable__c: true) if (anyBillable)
		// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number, 2026-11-17)
		} ++ reportNumberFields(ready, r.reportKey, cfg) ++ stateFields(cfg)
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number, 2026-11-17)
	}

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number, 2026-11-17)
// Human-readable Emburse report number(s) for one Certinia report: the distinct reportId values of its lines in this run,
// sorted, joined with ", " and clipped to the field length (80). Empty object when cfg.reportNumberField is blank or no number is known.
fun reportNumberFields(ready, reportKey, cfg) = do {
	var numbers = ((ready filter ((x) -> (x.reportKey == reportKey) and (not isEmpty(x.reportNumber default "")))) map ((x) -> x.reportNumber as String)) distinctBy ((n) -> n) orderBy ((n) -> n)
	---
	if (isEmpty(cfg.reportNumberField default "") or isEmpty(numbers)) {}
	else { (cfg.reportNumberField): ExpenseMap::clip(numbers joinBy ", ", 80) }
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (report number, 2026-11-17)

// Expenses whose report was upserted successfully get that report's Id; the rest are rejected
fun expenseRecords(ready, reportResults, cfg) = do {
	var annotated = ready map (r) -> do {
		var rr = ((reportResults default []) filter ($.key == r.reportKey))[0]
		---
		{ ready: r, reportOk: (rr.successful default false), reportId: (rr.id default null) }
	}
	---
	{
		records: (annotated filter ($.reportOk)) map (a) -> ((a.ready.record default {}) ++ { pse__Expense_Report__c: a.reportId } ++ stateFields(cfg)),
		blocked: (annotated filter (not $.reportOk)) map (a) -> { lineKey: a.ready.lineKey, outcome: "REJECTED", reason: "REPORT_UPSERT_FAILED" }
	}
}

// ---------------------------------------------------------------- results to outcomes
var transientCodes = ["UNABLE_TO_LOCK_ROW", "REQUEST_LIMIT_EXCEEDED", "SERVER_UNAVAILABLE", "UNABLE_TO_LOCK", "ENTITY_IS_LOCKED"]

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (error detail on the outcome, 2026-11-30)
// The Certinia error message is kept (clipped to 300 characters) so the Salesforce run record can show why a line failed.
// It travels only in the run report (Run_State_Store and the EIR record), never in a log or an email.
fun detailOf(r) = do {
	var text = (r.errorMessage default "") as String
	---
	if (isEmpty(text)) {} else { detail: (if (sizeOf(text) > 300) text[0 to 299] else text) }
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (error detail on the outcome, 2026-11-30)
fun classify(r) =
	if (r.successful)
		{ outcome: (if (r.created == false) "UPDATED" else "CREATED"), reason: null }
	else if (transientCodes contains (r.errorCode default ""))
		({ outcome: "FAILED", reason: r.errorCode } ++ detailOf(r)) // CRTN-234/245 2026-11-30: detail
	else
		({ outcome: "REJECTED", reason: "CERTINIA_" ++ (r.errorCode default "ERROR") } ++ detailOf(r)) // CRTN-234/245 2026-11-30: detail

// One outcome per expense result (same order as sent)
fun outcomesFrom(results) =
	(results default []) map (r) -> ({ lineKey: r.key } ++ classify(r) ++ { dryRun: r.dryRun default false })

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (error reasons in the run report, 2026-11-30)
// Text for the run report: one line, clipped. Descriptions come from Mule errors (technical text); payloads are never added.
fun oneLine(text, max: Number) = do {
	var t = ((text default "") as String) replace /\s+/ with " "
	---
	if (sizeOf(t) > max) t[0 to max - 1] else t
}
// failedDays entry: <dateFilter>:<day or owner>:<why Emburse did not answer>
fun failedDayEntry(pass, day, description) = do {
	var why = oneLine(description, 200)
	---
	((pass.filter default "submitDate") ++ ":" ++ ((pass.ownerId default day) as String)) ++ (if (isEmpty(why)) "" else ":" ++ why)
}
// A day with more reports than the paging cap serves is listed as failed too, so the run shows COMPLETED_WITH_ERRORS
fun truncatedDayEntry(pass, day) = ((pass.filter default "submitDate") ++ ":" ++ (day as String) ++ ":MORE_REPORTS_THAN_PAGING_CAP")
// Run-level error message: the description plus the component that raised it
fun runErrorMessage(description, component) = do {
	var where = oneLine(component, 200)
	---
	oneLine(description, 1500) ++ (if (isEmpty(where)) "" else " [at " ++ where ++ "]")
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (error reasons in the run report, 2026-11-30)

// ---------------------------------------------------------------- run report
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (request echo in the run report, 2026-11-24)
// request (optional): the validated request; trigger, reportIds, employeeIds and projectKeys are echoed so the Salesforce console can show them.
// CRTN-234/245 2026-11-25: the two halves of an adjustment (offset line + new line) are folded to ONE outcome (ExpenseAdjust::fold) before counting.
fun runState(runId, status, dryRun, lookbackDays, startedAt, finishedAt, rawOutcomes, daysScanned, truncatedDays, error, request = null, failedDays = [], cleared = []) = do { // CRTN-234/245 2026-12-04: cleared gap keys
	var outcomes = ExpenseAdjust::fold(rawOutcomes default [])
	var allGaps = ExpenseGaps::build(outcomes) // CRTN-234/245 2026-12-04: data-gap register
	---
	{
	(trigger: request.trigger) if (request.trigger != null),
	(reportIds: request.reportIds) if (not isEmpty(request.reportIds default [])),
	(employeeIds: request.employeeIds) if (not isEmpty(request.employeeIds default [])),
	(projectKeys: request.projectKeys) if (not isEmpty(request.projectKeys default [])),
	(milestoneKeys: request.milestoneKeys) if (not isEmpty(request.milestoneKeys default [])),
	(lineStatuses: request.lineStatuses) if (not isEmpty(request.lineStatuses default [])),
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (request echo in the run report, 2026-11-24)
	runId: runId,
	status: status,
	dryRun: dryRun,
	lookbackDays: lookbackDays,
	startedAt: startedAt,
	finishedAt: finishedAt,
	daysScanned: daysScanned,
	truncatedDays: truncatedDays default [],
	// CRTN-234/245 2026-11-27: days (or pages) Emburse did not answer for after the retries; the run went on without them
	(failedDays: failedDays) if (not isEmpty(failedDays default [])),
	counts: ExpenseOutcomes::counts(outcomes default []),
	reasons: ExpenseOutcomes::byReason(outcomes default []),
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (exceptions total, so a capped list is recognisable, 2026-11-30)
	exceptionsTotal: sizeOf((outcomes default []) filter ($.outcome == "REJECTED" or $.outcome == "FAILED")),
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (exceptions total, 2026-11-30)
	exceptions: take(((outcomes default []) filter ($.outcome == "REJECTED" or $.outcome == "FAILED")) map ((o) -> o - "gap"), 1000), // CRTN-234/245 2026-12-04: the gap entry is not part of the exception list
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (data-gap register, 2026-12-04)
	// gaps: one entry per distinct gap (ExpenseGaps::build), capped at 5000 with gapsTotal; cleared: gap keys whose lookup worked in this run.
	gapsTotal: sizeOf(allGaps),
	gaps: take(allGaps, 5000),
	cleared: take(ExpenseGaps::clearedKeys(cleared, allGaps), 5000),
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (data-gap register, 2026-12-04)
	(error: error) if (error != null)
	}
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration
