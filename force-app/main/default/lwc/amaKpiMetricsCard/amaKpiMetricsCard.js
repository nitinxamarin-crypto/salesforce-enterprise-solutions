import { LightningElement, api, track } from 'lwc';

export default class AmaKpiMetricsCard extends LightningElement {
    @api value;
    @track showSoql = false;

    get data() { return this.value || {}; }
    get title() { return this.data.title || 'Executive KPIs'; }
    get subtitle() { return this.data.subtitle || ''; }
    get objectApiName() { return this.data.objectApiName || 'Analytics'; }
    get summaryNote() { return this.data.summaryNote || ''; }
    get soqlExecuted() { return this.data.soqlExecuted || ''; }
    get errorMessage() { return this.data.errorMessage || ''; }
    get soqlToggleLabel() { return this.showSoql ? 'Hide SOQL' : 'SOQL'; }

    get tiles() {
        return (this.data.tiles || []).map((t, i) => ({
            ...t,
            key: `tile-${i}`,
            tileClass: `kpi-tile kpi-accent-${t.tone || 'indigo'}`,
            badgeClass: `kpi-badge kpi-badge-${t.tone || 'indigo'}`
        }));
    }

    toggleSoql() {
        this.showSoql = !this.showSoql;
    }
}
