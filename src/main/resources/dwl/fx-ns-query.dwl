%dw 2.0
output application/json
var cfg = vars.fxProps
var targets = vars.fxTargets.targets
var home = (targets map ((t) -> t.homeNsId) distinctBy ((x) -> x)) joinBy ","
var trans = (targets map ((t) -> t.nsId) distinctBy ((x) -> x)) joinBy ","
var from = if (vars.fxFrom.mode == "id")
		"id > " ++ vars.fxFrom.value
	else
		"effectivedate >= TO_DATE('" ++ vars.fxFrom.value ++ "','YYYY-MM-DD')"
---
{
	q: "SELECT id, basecurrency, transactioncurrency, TO_CHAR(effectivedate,'YYYY-MM-DD') AS effdate, exchangerate FROM currencyrate WHERE basecurrency IN (" ++ home ++ ") AND transactioncurrency IN (" ++ trans ++ ") AND " ++ from ++ " ORDER BY id"
}
