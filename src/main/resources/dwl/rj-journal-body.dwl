%dw 2.0
output application/json
// payload: one planned journal (rj-plan.dwl). NetSuite journalEntry REST body; the journal is credit revenue / debit deferred revenue.
var p = vars.rjProps
var j = payload
---
{
	(customForm: { id: p.customForm }) if (not isEmpty(p.customForm)),
	subsidiary: { id: j.subsidiary },
	tranDate: j.tranDate,
	postingPeriod: { id: j.periodId as String },
	approved: p.approved,
	memo: j.memo,
	line: {
		items: j.nsLines map ((l) -> {
			account: { id: l.account },
			(debit: l.debit) if (l.debit != null),
			(credit: l.credit) if (l.credit != null),
			// project, class and location are per line: one journal can hold lines of several projects
			entity: { id: l.nsProject default j.nsProject },
			"class": { id: l.practice default j.practice },
			location: { id: l.location default j.location },
			memo: j.memo
		})
	}
}
