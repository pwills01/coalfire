import { createElement } from 'lwc';
import EmburseSyncEnvironmentBanner from 'c/emburseSyncEnvironmentBanner';

function mount(hostname) {
    Object.defineProperty(window, 'location', { value: { hostname }, writable: true, configurable: true });
    const element = createElement('c-emburse-sync-environment-banner', { is: EmburseSyncEnvironmentBanner });
    document.body.appendChild(element);
    return element;
}

describe('c-emburse-sync-environment-banner', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('labels a sandbox org domain', () => {
        const element = mount('coalfire--staging.sandbox.lightning.force.com');
        expect(element.shadowRoot.querySelector('[data-id="environment"]').label).toBe('Sandbox');
    });

    it('labels any other org domain as production', () => {
        const element = mount('coalfire.lightning.force.com');
        expect(element.shadowRoot.querySelector('[data-id="environment"]').label).toBe('Production');
    });
});
