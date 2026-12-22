import { LightningElement, api, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';

export default class AmaRecordSpotlightCard extends NavigationMixin(LightningElement) {
    @api value;
    @track showSoql = false;

    get data() { return this.value || {}; }
    get title() { return this.data.title || 'Record Spotlight'; }
    get subtitle() { return this.data.subtitle || ''; }
    get objectLabel() { return this.data.objectLabel || this.data.objectApiName || 'Record'; }
    get recordId() { return this.data.recordId || ''; }
    get statusBadge() { return this.data.statusBadge || ''; }
    get statusPillClass() { return `spot-status spot-tone-${this.data.statusTone || 'indigo'}`; }
    get fields() { return this.data.fields || []; }
    get relatedItems() { return this.data.relatedItems || []; }
    get soqlExecuted() { return this.data.soqlExecuted || ''; }
    get errorMessage() { return this.data.errorMessage || ''; }
    get soqlToggleLabel() { return this.showSoql ? 'Hide SOQL' : 'SOQL'; }

    toggleSoql() {
        this.showSoql = !this.showSoql;
    }

    handleOpenRecord() {
        if (!this.recordId) return;
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: {
                recordId: this.recordId,
                actionName: 'view'
            }
        });
    }
}
