import { LightningElement, api } from 'lwc';

/**
 * Read-only details of an Emburse import run (CRTN-234/245, 2026-11-30).
 *
 * A run is an audit log. The standard Details panel and Dynamic Forms show an edit pencil to a System Administrator
 * (Modify All Data and Edit Read Only Fields override read-only), so this component renders the fields with
 * lightning-output-field inside lightning-record-view-form: no edit control exists at all. The sections follow the
 * layout "Expense Import Run Layout"; a new run field must be added to SECTIONS here.
 */
const SECTIONS = [
    {
        name: 'summary',
        label: 'Run summary',
        columns: [
            ['Name', 'Status__c', 'Mode__c', 'Needs_Attention__c'],
            ['Trigger__c', 'Requested_By__c', 'OwnerId', 'Run_Id__c']
        ]
    },
    {
        name: 'counts',
        label: 'Counts',
        columns: [
            ['Received__c', 'Imported_Lines__c', 'Created_Count__c', 'Updated_Count__c', 'Adjusted__c'],
            ['Skipped_Duplicate__c', 'Excluded__c', 'Rejected__c', 'Failed__c', 'Failed_Days_Count__c', 'Summary__c']
        ]
    },
    {
        name: 'timing',
        label: 'Timing',
        columns: [
            ['Started_At__c', 'Finished_At__c', 'Duration_Seconds__c'],
            ['Lookback_Days__c', 'Poll_Attempts__c']
        ]
    },
    {
        name: 'asked',
        label: 'What was asked',
        columns: [
            ['Report_Ids__c', 'Employee_Ids__c'],
            ['Project_Keys__c', 'Milestone_Keys__c', 'Line_Statuses__c', 'Dry_Run__c']
        ]
    },
    {
        name: 'result',
        label: 'Result and errors',
        columns: [['Failed_Days__c', 'Error_Text__c', 'Exceptions_Json__c', 'Reasons_Json__c']]
    },
    {
        name: 'system',
        label: 'System Information',
        columns: [['CreatedById'], ['LastModifiedById']]
    }
];

export default class EmburseImportRunDetails extends LightningElement {
    /** Id of the run record (set by the record page). */
    @api recordId;
    /** API name of the object (set by the record page). */
    @api objectApiName;

    /**
     * Sections with their columns and fields, ready for the template.
     * @returns {Array} sections with keyed columns and fields
     */
    get sections() {
        return SECTIONS.map((section) => {
            const wide = section.columns.length === 1;
            return {
                name: section.name,
                label: section.label,
                columns: section.columns.map((fields, index) => ({
                    key: `${section.name}-${index}`,
                    cssClass: wide
                        ? 'slds-col slds-size_1-of-1'
                        : 'slds-col slds-size_1-of-1 slds-medium-size_1-of-2',
                    fields: fields.map((apiName) => ({ apiName }))
                }))
            };
        });
    }

    /**
     * All sections start open, like the standard Details panel.
     * @returns {string[]} section names
     */
    get activeSections() {
        return SECTIONS.map((section) => section.name);
    }
}
