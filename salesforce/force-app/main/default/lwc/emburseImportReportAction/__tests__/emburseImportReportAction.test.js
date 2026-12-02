// Jest tests of the Expense Report quick action. Written locally; NOT executed (no Jest setup exists in this folder yet).
import { createElement } from 'lwc';
import EmburseImportReportAction from 'c/emburseImportReportAction';
import LightningConfirm from 'lightning/confirm';
import getSettings from '@salesforce/apex/EmburseImportController.getSettings';
import startRunForExpenseReport from '@salesforce/apex/EmburseImportController.startRunForExpenseReport';

jest.mock('@salesforce/apex/EmburseImportController.getSettings', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseImportController.startRunForExpenseReport', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('lightning/confirm', () => ({ __esModule: true, default: { open: jest.fn() } }), { virtual: true });
jest.mock('@salesforce/customPermission/Emburse_Import_Run', () => ({ __esModule: true, default: true }), { virtual: true });

const flushPromises = async () => {
    for (let i = 0; i < 6; i++) {
        // eslint-disable-next-line no-await-in-loop
        await Promise.resolve();
    }
};

function mount() {
    const element = createElement('c-emburse-import-report-action', { is: EmburseImportReportAction });
    element.recordId = 'a00000000000001AAA';
    document.body.appendChild(element);
    return element;
}

describe('c-emburse-import-report-action', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('does nothing when the confirmation is cancelled', async () => {
        getSettings.mockResolvedValue({ manualLineStatuses: 'Approved' });
        LightningConfirm.open.mockResolvedValue(false);
        const element = mount();

        await element.invoke();
        await flushPromises();

        expect(LightningConfirm.open).toHaveBeenCalledTimes(1);
        expect(LightningConfirm.open.mock.calls[0][0].message).toContain('Approved');
        expect(startRunForExpenseReport).not.toHaveBeenCalled();
    });

    it('starts the import for the record and shows a success toast', async () => {
        getSettings.mockResolvedValue({ manualLineStatuses: 'Approved, Paid' });
        LightningConfirm.open.mockResolvedValue(true);
        startRunForExpenseReport.mockResolvedValue({ name: 'EIR-00007' });
        const element = mount();
        const toastHandler = jest.fn();
        element.addEventListener('lightning__showtoast', toastHandler);

        await element.invoke();
        await flushPromises();

        expect(startRunForExpenseReport).toHaveBeenCalledWith({ expenseReportId: 'a00000000000001AAA' });
        expect(toastHandler.mock.calls[0][0].detail.variant).toBe('success');
        expect(toastHandler.mock.calls[0][0].detail.message).toContain('EIR-00007');
        expect(toastHandler.mock.calls[0][0].detail.message).toContain('{0}');
        expect(toastHandler.mock.calls[0][0].detail.messageData[0].label).toBe('Expense Import Console');
    });

    it('shows the refusal of Apex as an error toast', async () => {
        getSettings.mockResolvedValue({ manualLineStatuses: 'Approved' });
        LightningConfirm.open.mockResolvedValue(true);
        startRunForExpenseReport.mockRejectedValue({ body: { message: 'An import is already running.' } });
        const element = mount();
        const toastHandler = jest.fn();
        element.addEventListener('lightning__showtoast', toastHandler);

        await element.invoke();
        await flushPromises();

        expect(toastHandler.mock.calls[0][0].detail.variant).toBe('error');
        expect(toastHandler.mock.calls[0][0].detail.message).toBe('An import is already running.');
    });
});
