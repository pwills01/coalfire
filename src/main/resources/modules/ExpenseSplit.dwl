%dw 2.0
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Splits one Emburse line item into one entry per allocation and validates the split.
 * No FX math: amounts are taken as given by Emburse (exact decimals).
 *
 * cfg.currencyMode (update 2026-11-17, Trent Reese email; open decision Q-48 against the SDD):
 *   REIMBURSEMENT  amount = allocations[].amountSpentApproved, currency = line.currencySpentConverted,
 *                  split checked against line.amountApproved (falls back to amountSpentConverted)
 *   INCURRED       amount = allocations[].amount, currency = line.currencySpent, split checked against
 *                  line.amountSpent (the original build; also the default when cfg has no currencyMode)
 *   ORIGINAL_AND_REIMBURSEMENT (developer's Certinia field guide, 2026-11-24)
 *                  Expense: pse__Amount__c + CurrencyIsoCode = original (receipt) amount and currency (as INCURRED), and
 *                  pse__Reimbursement_Amount__c + pse__Reimbursement_Currency__c = converted amount and currency (as REIMBURSEMENT),
 *                  pse__Exchange_Rate_Resource_Defined__c = converted / original when the currencies differ.
 *                  Expense Report header: CurrencyIsoCode and pse__Reimbursement_Currency__c = reimbursement currency; the total is rolled up by Certinia.
 *   (the split is checked against the original amount in this mode)
 */

fun isReimbursement(cfg) = (cfg.currencyMode default "INCURRED") == "REIMBURSEMENT"

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (original and reimbursement currency, 2026-11-24)
fun isBoth(cfg) = (cfg.currencyMode default "INCURRED") == "ORIGINAL_AND_REIMBURSEMENT"

// Converted (reimbursement) amount of one allocation and currency of the line; used by ORIGINAL_AND_REIMBURSEMENT only
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (customer currency and amount, Q-96, 2026-11-25)
// Developer decision 2026-11-25 (Q-96): the reimbursement currency is the customer (resource) currency, line.currencyCustomer, and the amount is the
// allocation's share of line.amountCustomer, so Certinia keeps Emburse's own conversion instead of recalculating at its org rate
// (QA example: 38.95 GBP = 52.17 USD; Certinia alone gave 51.25). When Emburse sends no customer currency or amount the older fields are used
// (currencySpentConverted and allocations[].amountSpentApproved).
// Share of one allocation = percent / 100 when Emburse sends percent, else allocation amount / line amountSpent. Each share is rounded to 2 decimals
// and the LAST allocation takes the remainder, so the shares always add up to amountCustomer exactly (3 allocations of 33.33% do not lose a cent).
fun customerShare(line, alloc) = do {
	var pct = alloc.percent
	var spent = (line.amountSpent default 0) as Number
	---
	if (pct != null) ((pct as Number) / 100)
	else if (spent != 0) (((alloc.amount default 0) as Number) / spent)
	else 0
}
fun round2(x) = round(x * 100) / 100

// Splits any line total into one rounded amount per allocation, by the same share used for customerAmounts
// (percent, or allocation amount / amountSpent); the last allocation takes the remainder so the parts always
// add up to the total exactly. Used for both the customer-currency split and, below, the original-currency split.
fun shareAmounts(line, total) = do {
	var allocs = line.allocations default []
	var n = sizeOf(allocs)
	var rounded = allocs map ((a) -> round2((total as Number) * customerShare(line, a)))
	---
	rounded map ((r, i) -> if (i == (n - 1)) round2((total as Number) - (if (i == 0) 0 else sum(rounded[0 to (i - 1)]))) else r)
}

fun customerAmounts(line) = shareAmounts(line, line.amountCustomer default 0)

fun hasCustomer(line) = (not isEmpty(line.currencyCustomer default "")) and (line.amountCustomer != null)

fun reimbursementCurrency(line) =
	if (hasCustomer(line)) line.currencyCustomer else line.currencySpentConverted

fun reimbursementAmount(line, alloc) = do {
	var allocs = line.allocations default []
	var idx = ((allocs map ((a) -> a.allocationId)) indexOf alloc.allocationId)
	---
	if (hasCustomer(line) and (idx >= 0)) customerAmounts(line)[idx]
	else alloc.amountSpentApproved
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (customer currency and amount, Q-96, 2026-11-25)

// start - CRTN-234/245 - Sudarshan -  original-currency per-allocation amount (Q-136, 2026-12-17)
// Emburse never sends a per-allocation amount in the line's original currency - allocations[].amount is always in
// the converted/customer currency (confirmed live against the Emburse QA API, report QA0056944183: no original-currency
// field exists on the allocation object). So the "original receipt" Expense fields (pse__Amount__c + CurrencyIsoCode,
// as incurred) cannot use alloc.amount directly without a currency mismatch - that was the SPLIT_INVALID bug (Q-136)
// and, for the Expense record itself, a silent amount/currency mismatch once the line imports. The fix: split the
// line's own original total (line.amountSpent, already in currencySpent) across allocations the same way
// customerAmounts splits amountCustomer, using the same proportional share.
fun originalAmounts(line) = shareAmounts(line, line.amountSpent default 0)

fun originalAllocationAmount(line, alloc) = do {
	var allocs = line.allocations default []
	var idx = ((allocs map ((a) -> a.allocationId)) indexOf alloc.allocationId)
	---
	if (idx >= 0) originalAmounts(line)[idx] else round2(((line.amountSpent default 0) as Number) * customerShare(line, alloc))
}
// end - CRTN-234/245 - Sudarshan -  original-currency per-allocation amount (Q-136, 2026-12-17)

// Certinia field pse__Exchange_Rate_Resource_Defined__c: converted / original, 6 decimals, only when the currencies differ and both amounts are non-zero. Otherwise null.
fun exchangeRate(originalAmount, originalCurrency, convertedAmount, convertedCurrency) =
	if (isEmpty(originalCurrency default "") or isEmpty(convertedCurrency default "") or (originalCurrency == convertedCurrency)) null
	else if (((originalAmount default 0) == 0) or ((convertedAmount default 0) == 0)) null
	else ((convertedAmount as Number) / (originalAmount as Number)) as String {format: "0.000000"} as Number
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (original and reimbursement currency, 2026-11-24)

// Amount written to Certinia for one allocation
fun allocationAmount(alloc, cfg = {}) =
	if (isReimbursement(cfg)) alloc.amountSpentApproved else alloc.amount

// Total of the line that the allocation amounts must add up to
// start - CRTN-234/245 - Sudarshan -  SPLIT_INVALID currency-mismatch fix (Q-136, 2026-12-17): allocations[].amount is always in
// the converted/customer currency (confirmed live against the Emburse QA API, report QA0056944183 - no original-currency field
// exists on the allocation object), so the non-reimbursement branch must compare against the line's converted amount too, not amountSpent.
fun lineAmount(line, cfg = {}) =
	if (isReimbursement(cfg)) (line.amountApproved default line.amountSpentConverted)
	else (line.amountSpentConverted default line.amountCustomer default line.amountSpent)
// end - CRTN-234/245 - Sudarshan -  SPLIT_INVALID currency-mismatch fix (Q-136, 2026-12-17)

// Currency written to Certinia for the line
fun lineCurrency(line, cfg = {}) =
	if (isReimbursement(cfg)) line.currencySpentConverted else line.currencySpent

// Sum of the allocation amounts (0 when there are none)
fun allocationTotal(line, cfg = {}) =
	(line.allocations default []) reduce ((a, acc = 0) -> acc + (allocationAmount(a, cfg) default 0))

// True when the allocation amounts add up to the line total (tolerance half a cent)
fun splitIsValid(line, cfg = {}) =
	abs(allocationTotal(line, cfg) - (lineAmount(line, cfg) default 0)) < 0.005

// One { line, alloc } pair per allocation
fun splitLine(line) =
	(line.allocations default []) map (a) -> { line: line, alloc: a }
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration
