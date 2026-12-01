%dw 2.0
output application/java
var cfg = vars.psProps
var names = (vars.psRun.invoiceNames default []) filter ((n) -> (n as String) matches /^[A-Za-z0-9_-]{1,40}$/)
var status = cfg.f.status
var scope = if (not isEmpty(names))
		" AND Name IN ('" ++ (names joinBy "','") ++ "')"
	else if (vars.psRun.mode == "FULL")
		""
	else
		" AND (" ++ status ++ " = null OR " ++ status ++ " != '" ++ cfg.paidLabel ++ "' OR LastModifiedDate >= LAST_N_DAYS:" ++ cfg.recheckDays ++ ")"
---
"SELECT Id, Name, " ++ (cfg.fieldList joinBy ", ") ++ " FROM " ++ cfg.object ++ " WHERE " ++ cfg.f.nsId ++ " != null" ++ scope ++ " ORDER BY Name LIMIT " ++ ((cfg.maxInvoices + 1) as String)
