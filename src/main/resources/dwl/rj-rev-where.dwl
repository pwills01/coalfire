%dw 2.0
output application/java
// WHERE clause for the headers to reverse: Discarded or Replaced after they were sent to NetSuite (ACKNOWLEDGED, not yet REVERSED).
// Not limited to the run month: a header discarded today may belong to any earlier month.
var cfg = vars.rjProps
var run = vars.rjRun
var names = (run.transactionNames default []) filter ((n) -> (n as String) matches /^[A-Za-z0-9_-]{1,40}$/)
var nameScope = if (not isEmpty(names)) " AND Name IN ('" ++ (names joinBy "','") ++ "')" else ""
var statuses = cfg.reversalStatuses map ((s) -> "'" ++ trim(s) ++ "'")
---
cfg.hf.status ++ " IN (" ++ (statuses joinBy ",") ++ ")"
	++ " AND " ++ cfg.hf.syncStatus ++ " = 'ACKNOWLEDGED'"
	++ nameScope
