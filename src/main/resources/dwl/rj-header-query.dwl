%dw 2.0
output application/java
var cfg = vars.rjProps
---
"SELECT Id, Name, " ++ ([cfg.hf.recDate, cfg.hf.process, cfg.hf.status, cfg.hf.syncStatus, cfg.hf.nsId, cfg.hf.nsNumber] joinBy ", ")
	++ " FROM " ++ cfg.headerObject ++ " WHERE " ++ vars.rjWhere ++ " ORDER BY Name"
