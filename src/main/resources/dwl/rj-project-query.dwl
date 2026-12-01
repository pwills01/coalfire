%dw 2.0
output application/java
// payload: one chunk of Certinia project Ids
var cfg = vars.rjProps
var ids = payload filter ((i) -> (i as String) matches /^[A-Za-z0-9]{15,18}$/)
// class: the project's practice carries the NetSuite class (same source as the invoice export); pf.practice is the fallback
var practiceCol = if ((isEmpty(cfg.pf.practiceRel)) or (isEmpty(cfg.pf.practiceClass))) [] else [cfg.pf.practiceRel ++ "." ++ cfg.pf.practiceClass]
// the project's company (a Foundations company, not the Certinia c2g company): matched to the c2g company by name
var companyCol = if ((isEmpty(cfg.pf.companyRel)) or (isEmpty(cfg.pf.companyName))) [] else [cfg.pf.companyRel ++ "." ++ cfg.pf.companyName]
---
"SELECT Id, " ++ (([cfg.pf.nsId, cfg.pf.practice, cfg.pf.costCenter] ++ practiceCol ++ companyCol) joinBy ", ")
	++ " FROM " ++ cfg.projectObject ++ " WHERE Id IN ('" ++ (ids joinBy "','") ++ "')"
