// Jest tests of emburseImportRunDetails. Written locally; NOT executed (no Jest setup exists in this folder yet).
import { createElement } from 'lwc';
import EmburseImportRunDetails from 'c/emburseImportRunDetails';

function mount() {
    const element = createElement('c-emburse-import-run-details', { is: EmburseImportRunDetails });
    element.recordId = 'a0X000000000001AAA';
    element.objectApiName = 'Emburse_Import_Run__c';
    document.body.appendChild(element);
    return element;
}

describe('c-emburse-import-run-details', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('shows the six sections of the run layout', () => {
        const element = mount();
        const sections = element.shadowRoot.querySelectorAll('lightning-accordion-section');
        expect(Array.from(sections).map((section) => section.label)).toEqual([
            'Run summary',
            'Counts',
            'Timing',
            'What was asked',
            'Result and errors',
            'System Information'
        ]);
    });

    it('shows the 36 run fields as output fields and never as input fields', () => {
        const element = mount();
        expect(element.shadowRoot.querySelectorAll('lightning-output-field').length).toBe(36);
        expect(element.shadowRoot.querySelectorAll('lightning-input-field').length).toBe(0);
    });

    it('passes the record id and object name to the record view form', () => {
        const element = mount();
        const form = element.shadowRoot.querySelector('lightning-record-view-form');
        expect(form.recordId).toBe('a0X000000000001AAA');
        expect(form.objectApiName).toBe('Emburse_Import_Run__c');
    });

    it('opens every section at the start', () => {
        const element = mount();
        const accordion = element.shadowRoot.querySelector('lightning-accordion');
        expect(accordion.activeSectionName.length).toBe(6);
    });
});
