%dw 2.0
output application/java
// What goes back to Certinia after a live run: the NetSuite link on each posted line, and the sync state on each header.
// A header is ACKNOWLEDGED only when every journal that holds one of its lines is posted (in this run or an earlier one).
var p = vars.rjProps
fun idx(arr, field) = (arr groupBy ((x) -> x[field] as String)) mapObject ((v, k) -> { (k): v[0] })
var plan = vars.rjPlan
var outcomes = vars.rjOutcomes default []
var okBy = idx((outcomes filter ((o) -> o.ok)), "externalId")
var failBy = idx((outcomes filter ((o) -> not o.ok)), "externalId")
var planBy = idx(plan.journals, "externalId")
// a real date-time, as the invoice export sends it: a text timestamp is rejected for a Date/Time field
var stamp = now()
fun done(a) = (a.action == "posted") or (okBy[a.externalId] != null)
fun failed(a) = (a.action == "error") or (failBy[a.externalId] != null)
fun txtMax(v, n) = if (sizeOf(v default "") > n) ((v default "")[0 to (n - 1)]) else (v default "")
var headerIds = (plan.allActions flatMap ((a) -> a.headerIds)) distinctBy ((h) -> h)
// reversing journals (Discarded/Replaced headers): a header is REVERSED once every one of its reversing journals is posted. A failure leaves the header
// ACKNOWLEDGED (so the next run tries again) and records the reason in lastError.
var rplan = vars.rjRevPlan default { journals: [], allActions: [] }
var rplanBy = idx(rplan.journals, "externalId")
var revHeaderIds = (rplan.allActions flatMap ((a) -> a.headerIds)) distinctBy ((h) -> h)
var reversalHeaders = flatten(revHeaderIds map ((hid) -> do {
	var js = rplan.allActions filter ((a) -> a.headerIds contains hid)
	var allDone = isEmpty(js filter ((a) -> okBy[a.externalId] == null))
	var bad = js filter ((a) -> (a.action == "error") or (failBy[a.externalId] != null))
	var firstBad = if (isEmpty(bad)) null else bad[0]
	var badMessage = if (firstBad == null) "" else (if (failBy[firstBad.externalId] != null) (failBy[firstBad.externalId].code ++ ": " ++ failBy[firstBad.externalId].message) else ((rplanBy[firstBad.externalId].problems joinBy ", ") ++ " (see the run result)"))
	var ref = js map ((a) -> (okBy[a.externalId].id as String) ++ " / " ++ (okBy[a.externalId].tranId as String))
	---
	if (allDone) [{
		Id: hid,
		(p.hf.syncStatus): p.reversedSyncStatus,
		(p.hf.lastSync): stamp,
		(p.hf.nsReversal): txtMax(ref joinBy ", ", 250)
	}]
	else if (not isEmpty(bad)) [{
		Id: hid,
		(p.hf.lastSync): stamp,
		(p.hf.lastError): txtMax("REVERSAL: " ++ badMessage, 250)
	}]
	else []
}))
---
{
	lines: if (isEmpty(p.lf.link)) [] else flatten(outcomes filter ((o) -> o.ok) map ((o) ->
		(planBy[o.externalId].lineIds default []) map ((id) -> { Id: id, (p.lf.link): (p.journalUrl replace "{id}" with (o.id as String)) })
	)),
	headers: reversalHeaders ++ flatten(headerIds map ((hid) -> do {
		var js = plan.allActions filter ((a) -> a.headerIds contains hid)
		var bad = js filter ((a) -> failed(a))
		var allDone = isEmpty(js filter ((a) -> not done(a)))
		var single = if (sizeOf(js) == 1) okBy[js[0].externalId] else null
		var firstBad = if (isEmpty(bad)) null else bad[0]
		var badMessage = if (firstBad == null) "" else (if (failBy[firstBad.externalId] != null) (failBy[firstBad.externalId].code ++ ": " ++ failBy[firstBad.externalId].message) else ((planBy[firstBad.externalId].problems joinBy ", ") ++ " (see the run result)"))
		---
		if (allDone) [{
			Id: hid,
			(p.hf.syncStatus): "ACKNOWLEDGED",
			(p.hf.lastSync): stamp,
			(p.hf.nsPeriod): vars.rjPeriod.periodname,
			(p.hf.nsDate): ((js map ((a) -> a.tranDate)) orderBy ((d) -> d))[-1],
			(p.hf.nsId): if (single != null) (single.id as String) else "MULTIPLE",
			(p.hf.nsNumber): if (single != null) (single.tranId as String) else "MULTIPLE"
		}]
		else if (not isEmpty(bad)) [{
			Id: hid,
			(p.hf.syncStatus): "ERROR",
			(p.hf.lastSync): stamp,
			(p.hf.lastError): txtMax(badMessage, 250)
		}]
		else []
	}))
}
