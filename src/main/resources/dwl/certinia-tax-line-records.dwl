%dw 2.0
output application/java
var p = vars.certiniaProps
fun set(name) = (name default "") != ""
// credit note lines do not have the recalculation flags, so they are only sent on invoices
var holdFlags = if (vars.route.kind == "INVOICE" and set(p.lineTaxValue)) ((p.lineTaxHoldFlags default "") splitBy ",") map trim($) filter ($ != "") else []
fun record(l) = { Id: l.lineId }
	++ (if (set(p.lineTaxAmount)) { (p.lineTaxAmount): l.taxAmount } else {})
	++ (if (set(p.lineTaxValue)) { (p.lineTaxValue): l.taxAmount } else {})
	++ (if (set(p.lineTaxValue) and set(p.lineTaxCode) and set(p.taxCodeId)) { (p.lineTaxCode): p.taxCodeId } else {})
	++ (holdFlags reduce ((f, acc = {}) -> acc ++ { (f): false }))
---
if (set(p.lineTaxAmount) or set(p.lineTaxValue)) ((vars.taxBody.lines default []) map record($)) else []
