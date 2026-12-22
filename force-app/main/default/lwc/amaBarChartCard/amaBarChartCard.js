import { LightningElement, api, track } from 'lwc';

export default class AmaBarChartCard extends LightningElement {
    @api value;
    @track showSoql = false;
    @track selectedLabel = '';

    get data() { return this.value || {}; }
    get title() { return this.data.title || 'Distribution Chart'; }
    get subtitle() { return this.data.subtitle || ''; }
    get objectApiName() { return this.data.objectApiName || 'Analytics'; }
    get totalLabel() { return this.data.totalLabel || ''; }
    get soqlExecuted() { return this.data.soqlExecuted || ''; }
    get errorMessage() { return this.data.errorMessage || ''; }
    get soqlToggleLabel() { return this.showSoql ? 'Hide SOQL' : 'SOQL'; }

    get bars() {
        return (this.data.bars || []).map((b, i) => {
            const width = Math.max(Number(b.percentOfMax || 0), 4);
            const isSel = this.selectedLabel === b.label;
            return {
                ...b,
                key: `bar-${i}`,
                rank: i + 1,
                rowClass: isSel ? 'chart-row chart-row-selected' : 'chart-row',
                fillClass: `chart-fill chart-fill-${b.tone || 'indigo'}`,
                fillStyle: `width: ${width}%;`
            };
        });
    }

    get hasBars() { return this.bars.length > 0; }

    get selectedBar() {
        return this.bars.find((b) => b.label === this.selectedLabel) || null;
    }

    handleSelectBar(evt) {
        const lbl = evt.currentTarget.dataset.label;
        this.selectedLabel = this.selectedLabel === lbl ? '' : lbl;
    }

    toggleSoql() {
        this.showSoql = !this.showSoql;
    }
}
