// Jest tests of the Milestone quick action. Written locally; NOT executed (no Jest setup exists in this folder yet).
// start - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync (new file)
import { createElement } from 'lwc';
import EmburseProjectSyncAction from 'c/emburseProjectSyncAction';
import LightningConfirm from 'lightning/confirm';
import getSettings from '@salesforce/apex/EmburseProjectSyncController.getSettings';
import startSyncForMilestone from '@salesforce/apex/EmburseProjectSyncController.startSyncForMilestone';

const mockPermissions = { run: true, admin: false };

jest.mock('@salesforce/apex/EmburseProjectSyncController.getSettings', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/EmburseProjectSyncController.startSyncForMilestone', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('lightning/confirm', () => ({ __esModule: true, default: { open: jest.fn() } }), { virtual: true });
jest.mock(
    '@salesforce/customPermission/Emburse_Project_Sync_Run',
    () => ({
        __esModule: true,
        get default() {
            return mockPermissions.run;
        }
    }),
    { virtual: true }
);
jest.mock(
    '@salesforce/customPermission/Emburse_Project_Sync_Admin',
    () => ({
        __esModule: true,
        get default() {
            return mockPermissions.admin;
        }
    }),
    { virtual: true }
);

const RECORD_ID = 'a01000000000001AAA';
const RUN = { recordId: 'a02000000000001AAA', name: 'EPSR-00007', dryRun: true };

const flushPromises = async () => {
    for (let i = 0; i < 6; i++) {
        // eslint-disable-next-line no-await-in-loop
        await Promise.resolve();
    }
};

function mount() {
    const element = createElement('c-emburse-project-sync-action', { is: EmburseProjectSyncAction });
    element.recordId = RECORD_ID;
    document.body.appendChild(element);
    return element;
}

// The jest transformer reads a custom permission import once, when the module loads, so a permission scenario needs a
// fresh module registry. Everything the scenario touches (lwc, the component and its mocks) is required inside it.
// Each fresh registry registers its own custom element, so every isolated element needs a tag name of its own.
let isolatedCount = 0;

function mountWithPermissions(run, admin) {
    let loaded;
    jest.isolateModules(() => {
        mockPermissions.run = run;
        mockPermissions.admin = admin;
        loaded = {
            create: require('lwc').createElement,
            Component: require('c/emburseProjectSyncAction').default,
            isolatedGetSettings: require('@salesforce/apex/EmburseProjectSyncController.getSettings').default,
            isolatedStart: require('@salesforce/apex/EmburseProjectSyncController.startSyncForMilestone').default,
            isolatedConfirm: require('lightning/confirm').default
        };
    });
    mockPermissions.run = true;
    mockPermissions.admin = false;
    isolatedCount += 1;
    const element = loaded.create(`c-emburse-project-sync-action-isolated-${isolatedCount}`, { is: loaded.Component });
    element.recordId = RECORD_ID;
    document.body.appendChild(element);
    return { element, ...loaded };
}

describe('c-emburse-project-sync-action', () => {
    beforeEach(() => {
        mockPermissions.run = true;
        mockPermissions.admin = false;
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('refuses a user without the permission and calls nothing', async () => {
        const { element, isolatedGetSettings, isolatedStart, isolatedConfirm } = mountWithPermissions(false, false);
        const toastHandler = jest.fn();
        element.addEventListener('lightning__showtoast', toastHandler);

        await element.invoke();
        await flushPromises();

        expect(isolatedGetSettings).not.toHaveBeenCalled();
        expect(isolatedConfirm.open).not.toHaveBeenCalled();
        expect(isolatedStart).not.toHaveBeenCalled();
        expect(toastHandler.mock.calls[0][0].detail.variant).toBe('error');
    });

    it('lets an administrator without the operator permission continue', async () => {
        const { element, isolatedGetSettings, isolatedConfirm } = mountWithPermissions(false, true);
        isolatedGetSettings.mockResolvedValue({ defaultDryRun: true });
        isolatedConfirm.open.mockResolvedValue(false);

        await element.invoke();
        await flushPromises();

        expect(isolatedConfirm.open).toHaveBeenCalledTimes(1);
    });

    it('does nothing when the confirmation is cancelled', async () => {
        getSettings.mockResolvedValue({ defaultDryRun: true });
        LightningConfirm.open.mockResolvedValue(false);
        const element = mount();

        await element.invoke();
        await flushPromises();

        expect(LightningConfirm.open).toHaveBeenCalledTimes(1);
        expect(LightningConfirm.open.mock.calls[0][0].message).toContain('dry run');
        expect(startSyncForMilestone).not.toHaveBeenCalled();
    });

    it('words the confirmation for a real sync when dry run is off', async () => {
        getSettings.mockResolvedValue({ defaultDryRun: false });
        LightningConfirm.open.mockResolvedValue(false);
        const element = mount();

        await element.invoke();
        await flushPromises();

        expect(LightningConfirm.open.mock.calls[0][0].message).toContain('Send the allocation');
    });

    it('starts the sync for the record and shows a success toast with a console link', async () => {
        getSettings.mockResolvedValue({ defaultDryRun: true });
        LightningConfirm.open.mockResolvedValue(true);
        startSyncForMilestone.mockResolvedValue(RUN);
        const element = mount();
        const toastHandler = jest.fn();
        element.addEventListener('lightning__showtoast', toastHandler);

        await element.invoke();
        await flushPromises();

        expect(startSyncForMilestone).toHaveBeenCalledWith({ milestoneId: RECORD_ID });
        const detail = toastHandler.mock.calls[0][0].detail;
        expect(detail.variant).toBe('success');
        expect(detail.title).toBe('Dry run queued');
        expect(detail.message).toContain('EPSR-00007');
        expect(detail.message).toContain('{0}');
        expect(detail.messageData[0].label).toBe('Emburse Import Console');
    });

    it('still asks for a confirmation when the settings cannot be read', async () => {
        getSettings.mockRejectedValue({ body: { message: 'no settings' } });
        LightningConfirm.open.mockResolvedValue(false);
        const element = mount();

        await element.invoke();
        await flushPromises();

        expect(LightningConfirm.open).toHaveBeenCalledTimes(1);
        expect(LightningConfirm.open.mock.calls[0][0].message).toContain('dry run');
    });

    it('shows the refusal of Apex as a sticky error toast', async () => {
        getSettings.mockResolvedValue({ defaultDryRun: true });
        LightningConfirm.open.mockResolvedValue(true);
        startSyncForMilestone.mockRejectedValue({ body: { message: 'A sync is already running.' } });
        const element = mount();
        const toastHandler = jest.fn();
        element.addEventListener('lightning__showtoast', toastHandler);

        await element.invoke();
        await flushPromises();

        const detail = toastHandler.mock.calls[0][0].detail;
        expect(detail.variant).toBe('error');
        expect(detail.message).toBe('A sync is already running.');
        expect(detail.mode).toBe('sticky');
    });
});
// end - CRTN-265/246 - Sudarshan - Certinia - Emburse Project Sync
