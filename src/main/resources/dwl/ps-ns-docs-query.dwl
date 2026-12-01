%dw 2.0
output application/json
---
{
	q: "SELECT id, tranid, TO_CHAR(trandate,'YYYY-MM-DD') AS trandt FROM transaction WHERE id IN (" ++ vars.psDocIds ++ ")"
}
