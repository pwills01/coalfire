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
// journals posted in an earlier run, read back from NetSuite by the internal id in the line link (vars.rjPriorJournals: id, tranid)
var priorBy = idx((vars.rjPriorJournals default []), "id")
// "id1, id2" in plan order. Unknown journals (not found in NetSuite) and a list longer than the 255-character field end with MULTIPLE.
fun joinRefs(refs, unknown, field) = do {
	var s = (refs map ((r) -> r[field])) joinBy ", "
	---
	if (isEmpty(refs)) "MULTIPLE"
	else if ((unknown > 0) or (sizeOf(s) > 255)) ((if (sizeOf(s) > 245) s[0 to 244] else s) ++ ", MULTIPLE")
	else s
}
// the NetSuite id and document number of the journal(s) of one planned action: this run's result, else the earlier journal(s) read back by id
fun refsOf(a) =
	if (okBy[a.externalId] != null) [{ id: okBy[a.externalId].id as String, number: okBy[a.externalId].tranId as String }]
	else ((a.linkedJournalIds default []) map ((jid) -> if (priorBy[jid] != null) { id: jid as String, number: priorBy[jid].tranid as String } else null)) filter ((r) -> r != null)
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
	lines: if (isEmpty(p.lf.link)) [] else (flatten(outcomes filter ((o) -> o.ok) map ((o) ->
		(planBy[o.externalId].lineIds default []) map ((id) -> { Id: id, (p.lf.link): (p.journalUrl replace "{id}" with (o.id as String)), ((p.lf.nsNumber): (o.tranId as String)) if (not isEmpty(p.lf.nsNumber)) })
	))
	// lines of journals posted in an earlier run get the document number too (once it is known), without touching their link
	++ (if (isEmpty(p.lf.nsNumber)) [] else flatten((plan.journals filter ((j) -> (j.action == "posted") and (sizeOf(j.linkedJournalIds default []) == 1) and (priorBy[j.linkedJournalIds[0]] != null))) map ((j) ->
		(j.lineIds default []) map ((id) -> { Id: id, (p.lf.nsNumber): (priorBy[j.linkedJournalIds[0]].tranid as String) })
	)))),
	headers: reversalHeaders ++ flatten(headerIds map ((hid) -> do {
		var js = plan.allActions filter ((a) -> a.headerIds contains hid)
		var bad = js filter ((a) -> failed(a))
		var allDone = isEmpty(js filter ((a) -> not done(a)))
		var refs = flatten(js map ((a) -> refsOf(a)))
		var unknown = sizeOf(js filter ((a) -> isEmpty(refsOf(a))))
		var firstBad = if (isEmpty(bad)) null else bad[0]
		var badMessage = if (firstBad == null) "" else (if (failBy[firstBad.externalId] != null) (failBy[firstBad.externalId].code ++ ": " ++ failBy[firstBad.externalId].message) else ((planBy[firstBad.externalId].problems joinBy ", ") ++ " (see the run result)"))
		---
		if (allDone) [{
			Id: hid,
			(p.hf.syncStatus): "ACKNOWLEDGED",
			(p.hf.lastSync): stamp,
			(p.hf.nsPeriod): vars.rjPeriod.periodname,
			(p.hf.nsDate): ((js map ((a) -> a.tranDate)) orderBy ((d) -> d))[-1],
			((p.hf.sentFlag): true) if (not isEmpty(p.hf.sentFlag)),
			(p.hf.nsId): joinRefs(refs, unknown, "id"),
			(p.hf.nsNumber): joinRefs(refs, unknown, "number")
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
