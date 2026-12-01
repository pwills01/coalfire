%dw 2.0
output application/json
---
{
	q: "SELECT id, status, foreigntotal, foreignamountunpaid FROM transaction WHERE type = 'CustInvc' AND id IN (" ++ vars.psIds ++ ")"
}
