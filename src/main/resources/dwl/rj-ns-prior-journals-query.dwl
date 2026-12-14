%dw 2.0
output application/json
// The journals that hold a header's lines but were posted in an earlier run (their lines carry a link with the journal's internal id):
// their document number is read back by internal id so the lines and the header can show it. Input: the payload, one batch of ids.
var ids = ((payload default []) map ((i) -> i as String)) filter ((i) -> i matches /^\d{1,12}$/)
---
{
	q: "SELECT id, tranid FROM transaction WHERE type = 'Journal' AND id IN (" ++ (ids joinBy ",") ++ ")"
}
