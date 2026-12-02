%dw 2.0
import mergeWith from dw::core::Objects
import modules::ExpenseMap
import modules::ExpenseSplit
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (ExpenseAdjust, new file 2026-11-25)
/**
 * Amount corrections after import (developer decision 2026-11-25, Q-90, A-29, A-36).
 *
 * Emburse changes the SAME line (same lineItemId), so the line key does not change. For every candidate whose key is already in Certinia
 * we compare the Emburse amount with what Certinia holds for that key. Existing Certinia lines are NEVER edited or deleted:
 *   - same amount and currency: the line is SKIPPED_DUPLICATE (as before)
 *   - different: an offset line reverses what Certinia holds, and a new line carries the new Emburse amount
 *       example: 100 imported, corrected to 10 -> keep 100, add -100 and add 10 (net 10)
 *
 * Keys. The first line keeps <key>. Adjustment lines are <key>~A<n>-<CUR> (offset, one per currency held) and <key>~V<n> (new amount),
 * where n counts the earlier adjustments (1, 2, ...). The family of a key is the line with that key plus every line <key>~...
 * The family total is added up per currency, so a currency change (100 USD corrected to 10 EUR) offsets the USD and adds the EUR.
 *
 * Date. cfg.adjustments.dateMode: RUN_DATE (default, a closed accounting period may refuse the original date) or ORIGINAL_DATE.
 * Outcomes. The two halves are written as separate Certinia lines but reported as ONE outcome for the Emburse line:
 * ADJUSTED when both worked, the failure when both failed the same way, FAILED ADJUSTMENT_PARTIAL when only one worked (needs a person).
 *
 * existing: Certinia lines found for the candidate keys (LIKE <key>%), with the key field, pse__Amount__c, CurrencyIsoCode and the
 * reimbursement fields. cfg.lineExternalIdField names the key field.
 */

var EPS = 0.005
var reimbFields = ["pse__Reimbursement_Currency__c", "pse__Reimbursement_Amount__c", "pse__Exchange_Rate_Resource_Defined__c"]

fun enabled(cfg) = (cfg.adjustments.enabled default false) == true
fun dateMode(cfg) = cfg.adjustments.dateMode default "RUN_DATE"
fun r2(n) = round(n * 100) / 100
fun keyOf(e, cfg) = ((e[cfg.lineExternalIdField default "Emburse_Line_ID__c"]) default "") as String
fun amt(e) = (e.pse__Amount__c default 0) as Number
fun cur(e) = (e.CurrencyIsoCode default "") as String

// The line with this key and every adjustment line below it
fun familyOf(rootKey, existing, cfg) =
	(existing default []) filter ((e) -> do {
		var k = keyOf(e, cfg)
		---
		(k == rootKey) or (k startsWith (rootKey ++ "~"))
	})

// Totals per currency: [{ currency, net, reimb, reimbCurrency }]
fun nets(family) =
	(family groupBy cur($)) pluck ((rows, c) -> {
		currency: c as String,
		net: r2(rows reduce ((r, acc = 0) -> acc + amt(r))),
		reimb: r2(rows reduce ((r, acc = 0) -> acc + ((r.pse__Reimbursement_Amount__c default 0) as Number))),
		reimbCurrency: (rows filter (not isEmpty($.pse__Reimbursement_Currency__c default "")))[0].pse__Reimbursement_Currency__c default null
	})

// Does Certinia hold something other than the Emburse amount?
fun changed(candidate, family) = do {
	var cc = candidate.record.CurrencyIsoCode default ""
	var a = (candidate.record.pse__Amount__c default 0) as Number
	var totals = nets(family)
	var mine = (totals filter ($.currency == cc))[0]
	---
	(abs((mine.net default 0) - a) >= EPS) or (not isEmpty(totals filter ((n) -> (n.currency != cc) and (abs(n.net) >= EPS))))
}

fun offsetLine(c, n, seq, date, cfg) = do {
	var field = cfg.lineExternalIdField default "Emburse_Line_ID__c"
	var k = c.lineKey ++ "~A" ++ seq ++ "-" ++ n.currency
	var base = c.record filterObject ((v, key) -> not (reimbFields contains (key as String)))
	var reimb =
		if (ExpenseSplit::isBoth(cfg) and (n.reimbCurrency != null))
			{
				pse__Reimbursement_Currency__c: n.reimbCurrency,
				pse__Reimbursement_Amount__c: r2(0 - n.reimb),
				pse__Exchange_Rate_Resource_Defined__c: ExpenseSplit::exchangeRate(abs(n.net), n.currency, abs(n.reimb), n.reimbCurrency)
			}
		else {}
	---
	c mergeWith {
		lineKey: k,
		record: (((base mergeWith {
			(field): k,
			pse__Amount__c: r2(0 - n.net),
			CurrencyIsoCode: n.currency,
			pse__Expense_Date__c: date,
			pse__Description__c: ExpenseMap::clip("Reverses earlier amount: " ++ (c.record.pse__Description__c default ""), 255)
		}) ++ reimb) filterObject ($ != null))
	}
}

fun newLine(c, seq, date, cfg) = do {
	var field = cfg.lineExternalIdField default "Emburse_Line_ID__c"
	var k = c.lineKey ++ "~V" ++ seq
	---
	c mergeWith { lineKey: k, record: (c.record mergeWith { (field): k, pse__Expense_Date__c: date }) }
}

// The lines to write for one corrected candidate: one offset per currency held, then the new amount
fun adjustLines(c, family, cfg, today) = do {
	var field = cfg.lineExternalIdField default "Emburse_Line_ID__c"
	var seq = (sizeOf(family filter ((e) -> keyOf(e, cfg) matches /.*~V[0-9]+$/)) + 1) as String
	var date = if (dateMode(cfg) == "ORIGINAL_DATE") c.record.pse__Expense_Date__c else (today as Date) as String { format: "yyyy-MM-dd" }
	var offsets = (nets(family) filter ((n) -> abs(n.net) >= EPS)) map ((n) -> offsetLine(c, n, seq, date, cfg))
	---
	offsets ++ [newLine(c, seq, date, cfg)]
}

// { duplicates: outcomes for lines that need nothing, remaining: lines still to write (new lines and adjustment lines) }
fun plan(candidates, existing, cfg, today = now()) = do {
	var items = (candidates default []) map ((c) -> do {
		var family = familyOf(c.lineKey, existing, cfg)
		---
		if (isEmpty(family))
			{ dup: null, lines: [c] }
		else if (not changed(c, family))
			{ dup: { lineKey: c.lineKey, outcome: "SKIPPED_DUPLICATE", reason: null }, lines: [] }
		else
			{ dup: null, lines: adjustLines(c, family, cfg, today) }
	})
	---
	{
		duplicates: (items filter ($.dup != null)) map ((i) -> i.dup),
		remaining: flatten(items map ((i) -> i.lines))
	}
}

// ---------------------------------------------------------------- outcomes
// <root>~A1-USD and <root>~V1 are halves of one adjustment. Folded to one outcome per Emburse line, so received = sum of outcomes still holds.
fun isHalf(o) = ((o.lineKey default "") as String) matches /.*~[AV][0-9]+(-[A-Z]{3})?/
fun rootOf(key) = ((key default "") as String) replace /~[AV][0-9]+(-[A-Z]{3})?$/ with ""

fun foldOne(root, rows) = do {
	var created = rows filter ($.outcome == "CREATED")
	var firstBad = (rows filter ($.outcome != "CREATED"))[0]
	var dry = not isEmpty(rows filter (($.dryRun default false) == true))
	---
	if (firstBad == null) { lineKey: root, outcome: "ADJUSTED", reason: null, dryRun: dry }
	// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (keep the error detail when halves are folded, 2026-11-30)
	else if (isEmpty(created)) ({ lineKey: root, outcome: firstBad.outcome, reason: firstBad.reason, dryRun: dry } ++ (if (firstBad.detail == null) {} else { detail: firstBad.detail }))
	// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (keep the error detail, 2026-11-30)
	else { lineKey: root, outcome: "FAILED", reason: "ADJUSTMENT_PARTIAL", dryRun: dry }
}

fun fold(outcomes) = do {
	var list = outcomes default []
	var halves = list filter isHalf($)
	var groups = halves groupBy rootOf($.lineKey)
	---
	(list filter (not isHalf($))) ++ (groups pluck ((rows, root) -> foldOne(root as String, rows)))
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (ExpenseAdjust, new file 2026-11-25)
