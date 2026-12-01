%dw 2.0
output application/java
// "ns" is a DataWeave keyword (namespace directive), so the NetSuite record is called nsRec
var nsRec = vars.nsDoc
var certLines = vars.doc.lines default []
var nsLines = nsRec.tax.lines default []
var okStatus = Mule::p('netsuite.avalara.okStatus')
// NetSuite lines carry the Certinia line id when the line id column exists. Without it, match by position: the lines were
// sent in Certinia order (replace=item), so this is only trusted when both sides have the same number of lines.
var haveIds = (not isEmpty(nsLines)) and isEmpty(nsLines filter (isEmpty($.externalLineId)))
var lines = if (haveIds) (nsLines map (l) -> { lineId: l.externalLineId, taxAmount: l.taxAmount default 0 })
	else if (sizeOf(nsLines) == sizeOf(certLines)) (nsLines map (l, i) -> { lineId: certLines[i].id, taxAmount: l.taxAmount default 0 })
	else []
var lineIds = lines map $.lineId
var unmatched = (certLines map $.id) filter (not (lineIds contains $))
var lineSum = (lines reduce ((l, acc = 0) -> acc + l.taxAmount)) default 0
var taxTotal = nsRec.taxTotal default 0
// Anything listed here stops the tax write-back (see "Tax result valid?" in prc-process-document-subflow)
var problems = [
	if ((not isEmpty(okStatus)) and ((nsRec.tax.avalaraStatus default "") != okStatus))
		"Avalara status is '" ++ (nsRec.tax.avalaraStatus default "empty") ++ "', expected '" ++ okStatus ++ "'"
	else null,
	if (sizeOf(lines) != sizeOf(certLines) or not isEmpty(unmatched))
		"NetSuite returned " ++ (sizeOf(nsLines) as String) ++ " lines for " ++ (sizeOf(certLines) as String) ++ " Certinia lines and " ++ (sizeOf(unmatched) as String) ++ " could not be matched"
	else null,
	if (abs(lineSum - taxTotal) >= 0.005)
		"Line tax " ++ (lineSum as String) ++ " does not equal the NetSuite tax total " ++ (taxTotal as String)
	else null
] filter ($ != null)
---
{
	taxTotal: taxTotal,
	lines: lines,
	problems: problems
}
