%dw 2.0
output application/java
fun idx(arr, field) = (arr groupBy ((x) -> x[field] as String)) mapObject ((v, k) -> { (k): v[0] })
var plan = vars.rjPlan
var wb = vars.rjWriteback default { lines: [], headers: [] }
var outcomes = vars.rjOutcomes default []
var okBy = idx((outcomes filter ((o) -> o.ok)), "externalId")
var failBy = idx((outcomes filter ((o) -> not o.ok)), "externalId")
fun r2(n) = round(n * 100) / 100
fun sumOf(a) = (a reduce ((x, acc = 0) -> acc + x))
fun failedItems(items) = (items default []) filter ((i) -> not i.successful)
var lineItems = vars.rjLineItems default []
var headerItems = vars.rjHeaderItems default []
// Certinia write failures (a failed row is listed with Salesforce's own code and message)
fun writeFailures(label, records, items) = ((records map ((r, i) -> { record: r, item: items[i] })) filter ((x) -> (x.item != null) and (not x.item.successful))) map ((x) -> {
	externalId: label ++ " " ++ x.record.Id,
	code: x.item.errors[0].statusCode default "CERTINIA_WRITE_FAILED",
	message: x.item.errors[0].message default (x.item.message default "Update failed")
})
var headerFailures = writeFailures("header", wb.headers, headerItems)
var lineFailures = (writeFailures("line", wb.lines, lineItems)) filter ($$ < 20)
var rplan = vars.rjRevPlan default { journals: [], skipped: [], summary: { headers: 0 }, period: null }
var rev = rplan.journals
var planBy = idx(plan.journals, "externalId")
var rplanBy = idx(rplan.journals, "externalId")
var revOn = vars.rjRun.reversalPeriod != null
var revHeaders = vars.rjRevHeaders default []
var revHeaderBy = idx(revHeaders, "Id")
var good = plan.journals filter ((j) -> j.action != "error")
var bySub = good groupBy ((j) -> j.subsidiary default "NA")
---
{
	runId: vars.runId,
	trigger: vars.rjRun.trigger,
	dryRun: vars.rjRun.dryRun,
	period: vars.rjRun.period,
	status: "COMPLETED",
	startedAt: vars.rjStartedAt,
	finishedAt: now() as String { format: "yyyy-MM-dd'T'HH:mm:ss'Z'" },
	netsuitePeriod: if (plan.period == null) null else { id: plan.period.id, name: plan.period.periodname, closed: plan.period.closed == "T", locked: plan.period.alllocked == "T" },
	summary: plan.summary ++ {
		posted: sizeOf(outcomes filter ((o) -> (o.ok) and (planBy[o.externalId] != null))),
		failed: sizeOf(outcomes filter ((o) -> (not o.ok) and (planBy[o.externalId] != null)))
	},
	written: {
		journalsPosted: sizeOf(outcomes filter ((o) -> o.ok)),
		journalsFailed: sizeOf(outcomes filter ((o) -> not o.ok)),
		linesUpdated: sizeOf(lineItems) - sizeOf(failedItems(lineItems)),
		linesFailed: sizeOf(failedItems(lineItems)),
		headersAcknowledged: sizeOf(wb.headers filter ((h) -> h[vars.rjProps.hf.syncStatus] == "ACKNOWLEDGED")),
		headersMarkedError: sizeOf(wb.headers filter ((h) -> h[vars.rjProps.hf.syncStatus] == "ERROR")),
		headersFailed: sizeOf(failedItems(headerItems)),
		headersReversed: sizeOf(wb.headers filter ((h) -> h[vars.rjProps.hf.syncStatus] == vars.rjProps.reversedSyncStatus))
	},
	journals: (plan.journals filter ($$ < 200)) map ((j) -> {
		externalId: j.externalId,
		subsidiary: j.subsidiary,
		project: j.project,
		nsProject: j.nsProject,
		projects: j.projects,
		tranDate: j.tranDate,
		action: if (okBy[j.externalId] != null) "posted-now" else if (failBy[j.externalId] != null) "failed" else j.action,
		lines: j.lineCount,
		headers: j.headerNames,
		debitTotal: j.debitTotal,
		creditTotal: j.creditTotal,
		nsLines: j.nsLines,
		netsuite: if (okBy[j.externalId] != null) { id: okBy[j.externalId].id, tranId: okBy[j.externalId].tranId, tranDate: okBy[j.externalId].tranDate, postingPeriod: okBy[j.externalId].postingPeriod } else null
	}),
	journalsTruncated: sizeOf(plan.journals) > 200,
	errors: ((plan.journals filter ((j) -> j.action == "error")) map ((j) -> {
		externalId: j.externalId,
		code: j.problems[0],
		problems: j.problems,
		message: "Not sent: " ++ (j.problems joinBy ", "),
		lines: (j.problemLines default []) filter ($$ < 5)
	})) ++ ((rev filter ((j) -> j.action == "error")) map ((j) -> {
	externalId: j.externalId,
	code: j.problems[0],
	problems: j.problems,
	message: "Reversal not sent: " ++ (j.problems joinBy ", "),
	lines: (j.problemLines default []) filter ($$ < 5)
})) ++ (outcomes filter ((o) -> not o.ok) map ((o) -> { externalId: o.externalId, code: o.code, message: o.message })) ++ headerFailures ++ lineFailures,
	skipped: plan.skipped filter ($$ < 200),
reversals: if (not revOn) null else {
	period: if (vars.rjRevPeriod == null) null else { id: vars.rjRevPeriod.id, name: vars.rjRevPeriod.periodname, closed: vars.rjRevPeriod.closed == "T", locked: vars.rjRevPeriod.alllocked == "T" },
	summary: rplan.summary ++ {
		posted: sizeOf(outcomes filter ((o) -> o.ok and (rplanBy[o.externalId] != null))),
		failed: sizeOf(outcomes filter ((o) -> (not o.ok) and (rplanBy[o.externalId] != null)))
	},
	journals: (rev filter ($$ < 200)) map ((j) -> {
		externalId: j.externalId,
		subsidiary: j.subsidiary,
		nsProject: j.nsProject,
		tranDate: j.tranDate,
		action: if (okBy[j.externalId] != null) "posted-now" else if (failBy[j.externalId] != null) "failed" else j.action,
		headers: j.headerNames,
		headerStatus: j.headerStatus,
		originalJournals: j.headerIds map ((hid) -> { header: revHeaderBy[hid].Name, journalId: revHeaderBy[hid][vars.rjProps.hf.nsId], journalNumber: revHeaderBy[hid][vars.rjProps.hf.nsNumber] }),
		debitTotal: j.debitTotal,
		creditTotal: j.creditTotal,
		nsLines: j.nsLines,
		problems: j.problems,
		netsuite: if (okBy[j.externalId] != null) { id: okBy[j.externalId].id, tranId: okBy[j.externalId].tranId, tranDate: okBy[j.externalId].tranDate, postingPeriod: okBy[j.externalId].postingPeriod } else null
	}),
	skipped: rplan.skipped filter ($$ < 200)
},
	reconciliation: bySub pluck ((js, sub) -> {
		subsidiary: sub,
		journals: sizeOf(js),
		certiniaRecognized: r2(sumOf(js map ((j) -> j.recognized))),
		journalRevenue: r2(sumOf(js map ((j) -> j.revenueEffect))),
		postedRevenue: r2(sumOf(js filter ((j) -> (j.action == "posted") or (okBy[j.externalId] != null)) map ((j) -> j.revenueEffect)))
	})
}
