%dw 2.0
output application/json
---
{
	q: "SELECT nl.previousdoc AS invid, nl.nextdoc AS docid, nl.nexttype AS doctype, nl.foreignamount AS amt FROM nextTransactionLineLink nl WHERE nl.linktype = 'Payment' AND nl.foreignamount IS NOT NULL AND nl.previousdoc IN (" ++ vars.psIds ++ ")"
}
