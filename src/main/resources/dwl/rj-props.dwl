%dw 2.0
output application/java
var hp = 'rj.certinia.header.field.'
var lp = 'rj.certinia.line.field.'
var pp = 'rj.certinia.project.field.'
---
{
	headerObject: Mule::p('rj.certinia.header.object'),
	lineObject: Mule::p('rj.certinia.line.object'),
	projectObject: Mule::p('rj.certinia.project.object'),
	companyObject: Mule::p('rj.certinia.company.object'),
	hf: {
		recDate: Mule::p(hp ++ 'recognizedDate'),
		process: Mule::p(hp ++ 'process'),
		status: Mule::p(hp ++ 'status'),
		syncStatus: Mule::p(hp ++ 'syncStatus'),
		lastSync: Mule::p(hp ++ 'lastSyncTime'),
		lastError: Mule::p(hp ++ 'lastError'),
		nsId: Mule::p(hp ++ 'nsJournalId'),
		nsNumber: Mule::p(hp ++ 'nsJournalNumber'),
		nsDate: Mule::p(hp ++ 'nsJournalDate'),
		nsPeriod: Mule::p(hp ++ 'nsPeriod'),
		nsReversal: Mule::p(hp ++ 'nsReversal'),
		sentFlag: Mule::p(hp ++ 'sentFlag')
	},
	lf: {
		header: Mule::p(lp ++ 'header'),
		accountType: Mule::p(lp ++ 'accountType'),
		milestoneRel: Mule::p(lp ++ 'milestoneRelationship'),
		milestoneProject: Mule::p(lp ++ 'milestoneProject'),
		account: Mule::p(lp ++ 'account'),
		company: Mule::p(lp ++ 'company'),
		amount: Mule::p(lp ++ 'amount'),
		amountDoc: Mule::p(lp ++ 'amountDocument'),
		currency: Mule::p(lp ++ 'currency'),
		project: Mule::p(lp ++ 'project'),
		link: Mule::p(lp ++ 'link'),
		nsNumber: Mule::p(lp ++ 'nsJournalNumber')
	},
	pf: {
		nsId: Mule::p(pp ++ 'nsId'),
		practice: Mule::p(pp ++ 'practice'),
		practiceRel: Mule::p(pp ++ 'practiceRelationship'),
		practiceClass: Mule::p(pp ++ 'practiceClass'),
		costCenter: Mule::p(pp ++ 'costCenter'),
		companyRel: Mule::p(pp ++ 'companyRelationship'),
		companyName: Mule::p(pp ++ 'companyName')
	},
	committedStatus: Mule::p('rj.eligible.status'),
	reversalStatuses: Mule::p('rj.reversal.statuses') splitBy ",",
	reversedSyncStatus: Mule::p('rj.reversal.syncStatus'),
	eligibleAccountType: Mule::p('rj.eligible.accountType'),
	eligibleProcesses: Mule::p('rj.eligible.processes') splitBy ",",
	maxJournals: Mule::p('rj.run.maxJournals') as Number,
	maxLines: Mule::p('rj.run.maxLines') as Number,
	homeCurrency: Mule::p('rj.ns.homeCurrency'),
	customForm: Mule::p('rj.ns.customForm'),
	approved: Mule::p('rj.ns.approved') == "true",
	defaultLocation: Mule::p('rj.ns.defaultLocation'),
	journalUrl: Mule::p('rj.ns.journalUrl'),
	externalIdPrefix: Mule::p('rj.ns.externalIdPrefix')
}
