%dw 2.0
output application/json
// The NetSuite posting period that holds the requested month. Dates compare as MM/DD/YYYY on this account.
var month = vars.rjPeriodMonth default vars.rjRun.period
var start = (month ++ "-01") as Date { format: "yyyy-MM-dd" }
var endDate = (start + |P1M|) - |P1D|
---
{
	q: "SELECT id, periodname, TO_CHAR(startdate, 'YYYY-MM-DD') AS sd, TO_CHAR(enddate, 'YYYY-MM-DD') AS ed, closed, alllocked FROM accountingperiod WHERE isquarter = 'F' AND isyear = 'F' AND isadjust = 'F' AND startdate <= '"
		++ (endDate as String { format: "MM/dd/yyyy" }) ++ "' AND enddate >= '" ++ (start as String { format: "MM/dd/yyyy" }) ++ "'"
}
