import { LightningElement, api, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';

export default class AmaDataTableCard extends NavigationMixin(LightningElement) {
    @api value;
    @track searchTerm = '';
    @track sortField = '';
    @track sortAsc = true;
    @track showSoql = false;

    get data() {
        return this.value || {};
    }

    get title() {
        return this.data.title || 'Dynamic Data Table';
    }

    get subtitle() {
        return this.data.subtitle || '';
    }

    get objectApiName() {
        return this.data.objectApiName || 'Salesforce';
    }

    get errorMessage() {
        return this.data.errorMessage || '';
    }

    get soqlExecuted() {
        return this.data.soqlExecuted || '';
    }

    get soqlToggleLabel() {
        return this.showSoql ? 'Hide SOQL' : 'View SOQL';
    }

    get columns() {
        const cols = this.data.columns || [];
        return cols.map((c) => ({
            ...c,
            sortIndicator: this.sortField === c.apiName ? (this.sortAsc ? ' ▲' : ' ▼') : ''
        }));
    }

    get visibleRows() {
        const rawRows = this.data.rows || [];
        const term = (this.searchTerm || '').trim().toLowerCase();
        let mapped = rawRows.map((r, rIdx) => {
            const cells = (r.cells || []).map((c, cIdx) => ({
                ...c,
                key: `${r.recordId || rIdx}-${c.apiName || cIdx}`,
                isPrimary: cIdx === 0 && !!r.recordId,
                displayValue: c.value || '—',
                pillClass: `ama-pill ama-tone-${c.tone || 'neutral'}`
            }));
            return { ...r, cells };
        });

        if (term) {
            mapped = mapped.filter((r) =>
                r.cells.some((c) => (c.value || '').toLowerCase().includes(term))
            );
        }

        if (this.sortField) {
            const f = this.sortField;
            const dir = this.sortAsc ? 1 : -1;
            mapped = [...mapped].sort((a, b) => {
                const ca = (a.cells.find((c) => c.apiName === f) || {}).value || '';
                const cb = (b.cells.find((c) => c.apiName === f) || {}).value || '';
                return ca.localeCompare(cb, undefined, { numeric: true, sensitivity: 'base' }) * dir;
            });
        }
        return mapped;
    }

    get hasRows() {
        return this.visibleRows.length > 0;
    }

    get filteredCount() {
        return this.visibleRows.length;
    }

    handleSearch(evt) {
        this.searchTerm = evt.target.value;
    }

    handleSort(evt) {
        const field = evt.currentTarget.dataset.field;
        if (this.sortField === field) {
            this.sortAsc = !this.sortAsc;
        } else {
            this.sortField = field;
            this.sortAsc = true;
        }
    }

    toggleSoql() {
        this.showSoql = !this.showSoql;
    }

    handleOpenRecord(evt) {
        const recordId = evt.currentTarget.dataset.id;
        if (!recordId) return;
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: {
                recordId,
                actionName: 'view'
            }
        });
    }

    handleExportCsv() {
        const cols = this.data.columns || [];
        const rows = this.visibleRows;
        if (!cols.length || !rows.length) return;
        const header = cols.map((c) => `"${(c.label || '').replace(/"/g, '""')}"`).join(',');
        const body = rows
            .map((r) => r.cells.map((c) => `"${(c.value || '').replace(/"/g, '""')}"`).join(','))
            .join('\n');
        const blob = new Blob([`${header}\n${body}`], { type: 'text/csv;charset=utf-8;' });
        const url = URL.createObjectURL(blob);
        const a = document.createElement('a');
        a.href = url;
        a.download = `${this.objectApiName || 'data'}.csv`;
        a.click();
        URL.revokeObjectURL(url);
    }
}
