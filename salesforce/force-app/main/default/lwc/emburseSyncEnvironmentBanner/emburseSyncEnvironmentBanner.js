import { LightningElement } from 'lwc';

/**
 * Environment badge for the Emburse Sync Console, shown above the tabs. It reads the host name of the page (no Apex,
 * so it works for every user of the console): sandbox org domains contain ".sandbox.".
 */
export default class EmburseSyncEnvironmentBanner extends LightningElement {
    get environmentLabel() {
        const host = (window.location && window.location.hostname) || '';
        return host.includes('.sandbox.') ? 'Sandbox' : 'Production';
    }
}
