import { LightningElement, api, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';

export default class AmaTimelineCard extends NavigationMixin(LightningElement) {
    @api value;
    @track showSoql = false;

    get data() { return this.value || {}; }
    get title() { return this.data.title || 'Activity Timeline'; }
    get subtitle() { return this.data.subtitle || ''; }
    get objectApiName() { return this.data.objectApiName || 'Timeline'; }
    get soqlExecuted() { return this.data.soqlExecuted || ''; }
    get errorMessage() { return this.data.errorMessage || ''; }
    get soqlToggleLabel() { return this.showSoql ? 'Hide SOQL' : 'SOQL'; }

    get events() {
        return (this.data.events || []).map((e, i) => ({
            ...e,
            key: `ev-${i}`,
            dotClass: `tl-dot tl-dot-${e.tone || 'indigo'}`,
            pillClass: `tl-pill tl-pill-${e.tone || 'indigo'}`
        }));
    }

    get hasEvents() { return this.events.length > 0; }

    toggleSoql() {
        this.showSoql = !this.showSoql;
    }

    handleOpenRecord(evt) {
        const recordId = evt.currentTarget.dataset.id;
        if (!recordId) return;
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId, actionName: 'view' }
        });
    }
}
