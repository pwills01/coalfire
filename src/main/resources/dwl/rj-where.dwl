%dw 2.0
output application/java
// WHERE clause on the recognition header, shared by the header query and the line sub-select.
var cfg = vars.rjProps
var run = vars.rjRun
var start = (run.period ++ "-01") as Date { format: "yyyy-MM-dd" }
var endDate = (start + |P1M|) - |P1D|
var names = (run.transactionNames default []) filter ((n) -> (n as String) matches /^[A-Za-z0-9_-]{1,40}$/)
var nameScope = if (not isEmpty(names)) " AND Name IN ('" ++ (names joinBy "','") ++ "')" else ""
---
cfg.hf.status ++ " = '" ++ cfg.committedStatus ++ "'"
	++ " AND (" ++ cfg.hf.syncStatus ++ " = null OR " ++ cfg.hf.syncStatus ++ " != 'ACKNOWLEDGED')"
	++ " AND " ++ cfg.hf.recDate ++ " >= " ++ (start as String { format: "yyyy-MM-dd" })
	++ " AND " ++ cfg.hf.recDate ++ " <= " ++ (endDate as String { format: "yyyy-MM-dd" })
	// the "sent to NetSuite" checkbox: a header that was pushed is never exported again (blank property = no check)
	++ (if (isEmpty(cfg.hf.sentFlag)) "" else (" AND " ++ cfg.hf.sentFlag ++ " = false"))
	++ nameScope
