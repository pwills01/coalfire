%dw 2.0
output application/java
var cfg = vars.rjProps
var f = cfg.lf
var cols = [f.header, f.account, f.company, f.amount, f.amountDoc, f.currency, f.project, f.milestoneRel ++ "." ++ f.milestoneProject] ++ (if (isEmpty(f.link)) [] else [f.link])
// Certinia writes two lines per recognition (Income Statement and Balance Sheet, equal and opposite): only the Income Statement line carries the revenue amount
var typeFilter = if (isEmpty(cfg.eligibleAccountType)) "" else (" AND " ++ f.accountType ++ " = '" ++ cfg.eligibleAccountType ++ "'")
---
"SELECT Id, " ++ (cols joinBy ", ") ++ " FROM " ++ cfg.lineObject
	++ " WHERE " ++ f.header ++ " IN (SELECT Id FROM " ++ cfg.headerObject ++ " WHERE " ++ vars.rjWhere ++ ")" ++ typeFilter
	++ " ORDER BY Id LIMIT " ++ ((cfg.maxLines + 1) as String)
