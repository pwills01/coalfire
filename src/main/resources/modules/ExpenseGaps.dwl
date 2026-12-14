%dw 2.0
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (data-gap register, new file 2026-12-04)
/**
 * Data gaps of an import run: missing or wrong data in Certinia (or Salesforce) that a person can fix, for example an employee with no
 * Resource, a project number with no Project, a Resource with no Salesforce user, a missing Assignment or Milestone.
 * Rules of the data or business (SPLIT_INVALID, NOT_APPROVED, ...) are not gaps and stay in the run summary.
 *
 * gap entry (put on a REJECTED outcome by the lookup step): { gapType, key, name, refId, reportNumber, amount, currency, lineDate }
 * gaps    (run report): one entry per distinct type and key, not per line
 * cleared (run report): gap keys (type|key) whose lookup SUCCEEDED in this run; Salesforce uses it to auto-resolve open gaps
 */

// The unique key of a gap. Salesforce stores it in Gap_Key__c, so the format must not change.
fun gapKey(gapType, key) = ((gapType default "") as String) ++ "|" ++ ((key default "") as String)

// Gap entry for one line. line: a candidate or a ready line (both carry reportNumber and record).
fun entry(gapType, key, name, refId, line) = {
	gapType: gapType,
	key: ((key default "") as String),
	name: name,
	refId: refId,
	reportNumber: line.reportNumber,
	amount: line.record.pse__Amount__c,
	currency: line.record.CurrencyIsoCode,
	lineDate: line.record.pse__Expense_Date__c
}

// Cleared gap keys for the lookups that passed. Several types can be listed for one key.
fun clearedFor(gapTypes: Array<String>, key) = gapTypes map ((t) -> gapKey(t, key))

fun round2(n) = round(((n default 0) as Number) * 100) / 100

// One entry per distinct gap, sorted by key. outcomes: the run outcomes; the ones with a gap entry are aggregated.
// Amount is the sum in the currency of the first line; mixedCurrency is true when other currencies are not in the sum.
fun build(outcomes) = do {
	var withGap = (outcomes default []) filter ((o) -> o.gap != null)
	var groups = withGap groupBy ((o) -> gapKey(o.gap.gapType, o.gap.key))
	---
	(groups pluck ((rows, k) -> do {
		var gs = rows map ((o) -> o.gap)
		var cur = ((gs map ((g) -> (g.currency default "") as String))[0]) default ""
		var sameCur = gs filter ((g) -> ((g.currency default "") as String) == cur)
		var dates = ((gs map ((g) -> (g.lineDate default "") as String)) filter ((d) -> not isEmpty(d))) orderBy ((d) -> d)
		var reports = (((gs map ((g) -> (g.reportNumber default "") as String)) filter ((p) -> not isEmpty(p))) distinctBy ((p) -> p)) orderBy ((p) -> p)
		var nm = ((gs map ((g) -> (g.name default "") as String)) filter ((n) -> not isEmpty(n)))[0]
		var ref = ((gs map ((g) -> (g.refId default "") as String)) filter ((n) -> not isEmpty(n)))[0]
		---
		{
			gapKey: k as String,
			gapType: gs[0].gapType,
			key: gs[0].key,
			(name: nm) if (nm != null),
			(refId: ref) if (ref != null),
			lines: sizeOf(rows),
			amount: round2(sum(sameCur map ((g) -> (g.amount default 0) as Number))),
			currency: cur,
			mixedCurrency: sizeOf(sameCur) != sizeOf(gs),
			reports: reports,
			(firstLineDate: dates[0]) if (not isEmpty(dates))
		}
	})) orderBy ((g) -> g.gapKey)
}

// Cleared keys without duplicates, and without keys that are gaps in the same run (a key can never be both).
fun clearedKeys(cleared, gaps) = do {
	var gapKeys = (gaps default []) map ((g) -> g.gapKey)
	---
	((cleared default []) distinctBy ((c) -> c)) filter ((c) -> not (gapKeys contains c))
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (data-gap register, 2026-12-04)
