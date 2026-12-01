%dw 2.0
output application/java
var cfg = vars.psProps
fun r2(n) = round(n * 100) / 100
fun num(s) = if (s == null) 0 else (s as Number)
fun sumOf(list) = (list reduce ((x, acc = 0) -> acc + x))
// an existing Certinia value counts as unchanged only when it equals the new value (numbers to 2 places)
fun same(ex, v) = if (ex == null) false else if (v is Number) (r2(ex as Number) == v) else ((ex as String) == (v as String))
var invIdx = { ((vars.psNsInvoices default []) map ((i) -> { (i.id as String): i })) }
var linksByInv = (vars.psNsLinks default []) groupBy ((l) -> l.invid as String)
var docIdx = { ((vars.psNsDocs default []) map ((d) -> { (d.id as String): d })) }
var truncated = vars.psTruncated default []
var statusIdx = { ((cfg.statusLabels splitBy ",") map ((pair) -> { ((pair splitBy "=")[0]): (pair splitBy "=")[1] })) }
var rows = (vars.psCandidates default []) map ((c) -> do {
	var nsId = (c[cfg.f.nsId] default "") as String
	var inv = invIdx[nsId]
	var links = linksByInv[nsId] default []
	var cashLinks = links filter ((l) -> cfg.cashTypes contains l.doctype)
	var creditLinks = links filter ((l) -> cfg.creditTypes contains l.doctype)
	var otherLinks = links filter ((l) -> not ((cfg.cashTypes contains l.doctype) or (cfg.creditTypes contains l.doctype)))
	var cash = r2(sumOf(cashLinks map ((l) -> l.amt as Number)))
	var credits = r2(sumOf(creditLinks map ((l) -> l.amt as Number)))
	var other = r2(sumOf(otherLinks map ((l) -> l.amt as Number)))
	// latest cash payment: by transaction date, then highest internal id
	var cashDocs = (cashLinks map ((l) -> { id: l.docid as Number, date: docIdx[l.docid as String].trandt, number: docIdx[l.docid as String].tranid })) orderBy ((x) -> x.id)
	var last = if (isEmpty(cashDocs)) null else ((cashDocs orderBy ((x) -> x.date default ""))[-1])
	var total = num(inv.foreigntotal)
	var unpaid = num(inv.foreignamountunpaid)
	var after = {
		(cfg.f.status): (statusIdx[inv.status] default inv.status),
		(cfg.f.outstanding): r2(unpaid),
		(cfg.f.cash): cash,
		(cfg.f.credits): credits
	} ++ (if (last != null and last.date != null) { // a real Date, as the FX sync sends its date field: a text date is rejected by Salesforce ("value not of required type")
		(cfg.f.lastDate): (last.date as Date {format: "yyyy-MM-dd"}), (cfg.f.lastNumber): (last.number default "") } else {})
	var changed = (after pluck ((v, k) -> if (same(c[k as String], v)) null else (k as String))) filter ((k) -> k != null)
	var mismatch = (abs((total - unpaid) - (cash + credits + other)) > 0.01)
	var errorCode = if (not (nsId matches /^[0-9]+$/)) "INVALID_NETSUITE_ID"
		else if (truncated contains nsId) "NETSUITE_RESULT_TRUNCATED"
		else if (inv == null) "NETSUITE_NOT_FOUND"
		else null
	---
	{
		name: c.Name,
		id: c.Id,
		nsId: nsId,
		action: if (errorCode != null) "error" else if (mismatch) "review" else if (isEmpty(changed)) "unchanged" else "update",
		errorCode: errorCode,
		reason: if (errorCode == null and mismatch) "Applied amounts (cash + credits + other) do not equal total minus unpaid in NetSuite; not written" else null,
		changedFields: changed,
		before: { (cfg.fieldList map ((f) -> { (f): c[f] })) },
		after: after,
		nsTotal: total,
		nsUnpaid: unpaid,
		otherApplied: other
	}
})
var changes = rows filter ((r) -> r.action != "unchanged")
---
{
	summary: {
		candidates: sizeOf(rows),
		toUpdate: sizeOf(rows filter ((r) -> r.action == "update")),
		unchanged: sizeOf(rows filter ((r) -> r.action == "unchanged")),
		review: sizeOf(rows filter ((r) -> r.action == "review")),
		errors: sizeOf(rows filter ((r) -> r.action == "error")),
		withOtherApplied: sizeOf(rows filter ((r) -> r.otherApplied != 0))
	},
	changes: changes,
	records: (rows filter ((r) -> r.action == "update")) map ((r) -> { Id: r.id } ++ r.after)
}
