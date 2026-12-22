import { LightningElement, api, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import getRecordHandoffContext from '@salesforce/apex/ShsrEvidenceService.getRecordHandoffContext';
import checkCarrierForRecord from '@salesforce/apex/ShsrEvidenceService.checkCarrierForRecord';
import searchApprovedPolicies from '@salesforce/apex/ShsrEvidenceService.searchApprovedPolicies';
import buildDraft from '@salesforce/apex/ShsrEvidenceService.buildDraft';
import createConfirmedFollowUpTask from '@salesforce/apex/ShsrEvidenceService.createConfirmedFollowUpTask';
import runShiftReview from '@salesforce/apex/ShsrCommitmentIndexService.runShiftReview';

const SHIFT_SCOPE_OPTIONS = [
    { label: 'Due Before Shift End', value: 'DUE_BEFORE_SHIFT_END' },
    { label: 'Transferred & Due Before Shift End', value: 'TRANSFERRED_BEFORE_SHIFT_END' },
    { label: 'All Transferred Cases', value: 'TRANSFERRED_ONLY' },
    { label: 'All Open Commitments', value: 'ALL_OPEN' }
];

export default class ServiceHandoffWorkbench extends NavigationMixin(LightningElement) {
    _recordId;
    _objectApiName;
    _requestToken = 0;

    // Strictly on-demand: nothing is expanded or queried until the user clicks a button
    @track activePanel = null;
    @track isLoading = false;
    @track errorMessage = '';

    @track brief = null;
    @track carrierResult = null;
    @track policies = [];
    @track draftResult = null;
    @track taskResult = null;
    @track shiftReport = null;
    @track shiftScope = 'DUE_BEFORE_SHIFT_END';
    @track onlyAfterTransfer = false;

    @track taskSubject = '';
    @track taskDueDate = new Date().toISOString().slice(0, 10);
    @track taskDescription = '';
    @track showTaskConfirm = false;

    shiftScopeOptions = SHIFT_SCOPE_OPTIONS;

    @api
    get recordId() {
        return this._recordId;
    }
    set recordId(val) {
        if (val !== this._recordId) {
            this._recordId = val;
            this.resetRecordState();
        }
    }

    @api
    get objectApiName() {
        return this._objectApiName;
    }
    set objectApiName(val) {
        this._objectApiName = val;
    }

    /**
     * Console tab & record-switch safety:
     * Clear all previous record state and collapse active panel so stale data never bleeds across records.
     */
    resetRecordState() {
        this._requestToken += 1;
        this.activePanel = null;
        this.isLoading = false;
        this.errorMessage = '';
        this.brief = null;
        this.carrierResult = null;
        this.policies = [];
        this.draftResult = null;
        this.taskResult = null;
        this.showTaskConfirm = false;
        this.onlyAfterTransfer = false;
    }

    get hasActivePanel() { return this.activePanel !== null; }
    get isBriefPanel() { return this.activePanel === 'brief' && !!this.brief; }
    get isEvidencePanel() { return this.activePanel === 'evidence' && !!this.brief; }
    get isCarrierPanel() { return this.activePanel === 'carrier'; }
    get isPolicyPanel() { return this.activePanel === 'policy'; }
    get isActPanel() { return this.activePanel === 'act'; }
    get isShiftPanel() { return this.activePanel === 'shift'; }

    get briefBtnVariant() { return this.activePanel === 'brief' ? 'brand' : 'neutral'; }
    get evidenceBtnVariant() { return this.activePanel === 'evidence' ? 'brand' : 'neutral'; }
    get carrierBtnVariant() { return this.activePanel === 'carrier' ? 'brand' : 'neutral'; }
    get policyBtnVariant() { return this.activePanel === 'policy' ? 'brand' : 'neutral'; }
    get actBtnVariant() { return this.activePanel === 'act' ? 'brand' : 'neutral'; }
    get shiftBtnVariant() { return this.activePanel === 'shift' ? 'brand' : 'neutral'; }

    get hasSuggestions() { return !!this.brief && (this.brief.whereElseToLook || []).length > 0; }
    get hasPolicies() { return (this.policies || []).length > 0; }
    get hasAccountCases() { return !!this.brief && (this.brief.accountOpenCases || []).length > 0; }

    get briefAccountCasesDecorated() {
        return ((this.brief && this.brief.accountOpenCases) || []).map((ac) => ({
            ...ac,
            openCommitmentBadge: `${ac.openCommitmentCount} open`
        }));
    }

    get commitments() {
        return (this.brief && this.brief.commitments) ? this.brief.commitments : [];
    }
    get hasCommitments() { return this.commitments.length > 0; }

    get visibleTimeline() {
        if (!this.brief) return [];
        const list = this.onlyAfterTransfer
            ? (this.brief.changesSinceHandoff || [])
            : (this.brief.evidenceTimeline || []);
        return list.map((ev, idx) => ({
            ...ev,
            key: `${ev.sourceId || 'ev'}-${idx}`
        }));
    }
    get hasTimeline() { return this.visibleTimeline.length > 0; }

    get draftGuardrailsText() {
        return ((this.draftResult && this.draftResult.guardrailsApplied) || []).join(' | ');
    }

    get computedIdempotencyKey() {
        const slug = (this.taskSubject || 'followup').toLowerCase().replace(/[^a-z0-9]+/g, '-').slice(0, 40);
        return `SHSR-${this._recordId || 'rec'}-${this.taskDueDate || 'today'}-${slug}`;
    }

    get shiftCompletenessLabel() {
        if (!this.shiftReport) return '';
        return this.shiftReport.resultsComplete
            ? `Yes (${this.shiftReport.totalEvaluated} evaluated)`
            : `Truncated at ${this.shiftReport.candidateLimit}`;
    }

    get shiftItems() {
        return ((this.shiftReport && this.shiftReport.items) || []).map((r) => ({
            ...r,
            dueBadge: `Due ${r.dueAtLabel}`
        }));
    }
    get hasShiftItems() { return this.shiftItems.length > 0; }

    handleHidePanel() {
        this.activePanel = null;
        this.errorMessage = '';
    }

    async handleOpenPanel(evt) {
        const panel = evt.currentTarget.dataset.panel;
        if (this.activePanel === panel) {
            this.activePanel = null;
            return;
        }
        this.activePanel = panel;
        this.errorMessage = '';

        if ((panel === 'brief' || panel === 'evidence' || panel === 'act') && !this.brief && this._recordId) {
            await this.loadBrief();
        }
        if (panel === 'carrier') {
            await this.loadCarrier();
        } else if (panel === 'policy') {
            await this.loadPolicies();
        } else if (panel === 'shift') {
            await this.loadShiftReview(false);
        }
    }

    async loadBrief() {
        const expectedToken = ++this._requestToken;
        const expectedId = this._recordId;
        this.isLoading = true;
        try {
            const res = await getRecordHandoffContext({
                recordIdOrRef: expectedId,
                objectApiName: this._objectApiName || ''
            });
            if (expectedToken !== this._requestToken || expectedId !== this._recordId) return;
            const enriched = res ? { ...res } : {};
            if (enriched.accountOpenCases) {
                enriched.accountOpenCases = enriched.accountOpenCases.map((ac) => ({
                    ...ac,
                    openCommitmentBadge: `${ac.openCommitmentCount} open`
                }));
            }
            this.brief = enriched;
            this.taskSubject = enriched.recordNumber
                ? `Follow up on Case ${enriched.recordNumber} customer commitment`
                : 'Follow up on customer service commitment';
            this.taskDescription = enriched.nextCommitmentSummary || '';
        } catch (err) {
            if (expectedToken !== this._requestToken || expectedId !== this._recordId) return;
            this.errorMessage = (err && err.body && err.body.message) || String(err);
        } finally {
            if (expectedToken === this._requestToken) this.isLoading = false;
        }
    }

    async loadCarrier() {
        const expectedToken = ++this._requestToken;
        const expectedId = this._recordId;
        this.isLoading = true;
        try {
            const res = await checkCarrierForRecord({ recordIdOrRef: expectedId, audience: 'Employee' });
            if (expectedToken !== this._requestToken || expectedId !== this._recordId) return;
            this.carrierResult = res;
        } catch (err) {
            if (expectedToken !== this._requestToken) return;
            this.errorMessage = (err && err.body && err.body.message) || String(err);
        } finally {
            if (expectedToken === this._requestToken) this.isLoading = false;
        }
    }

    async loadPolicies() {
        const expectedToken = ++this._requestToken;
        const expectedId = this._recordId;
        this.isLoading = true;
        try {
            const res = await searchApprovedPolicies({ queryText: 'shipping label tracking handoff commitment' });
            if (expectedToken !== this._requestToken || expectedId !== this._recordId) return;
            this.policies = res || [];
        } catch (err) {
            if (expectedToken !== this._requestToken) return;
            this.errorMessage = (err && err.body && err.body.message) || String(err);
        } finally {
            if (expectedToken === this._requestToken) this.isLoading = false;
        }
    }

    async loadShiftReview(refreshFirst) {
        const expectedToken = ++this._requestToken;
        this.isLoading = true;
        try {
            const rep = await runShiftReview({
                scopeFilter: this.shiftScope,
                refreshFirst: !!refreshFirst
            });
            if (expectedToken !== this._requestToken) return;
            this.shiftReport = rep;
        } catch (err) {
            if (expectedToken !== this._requestToken) return;
            this.errorMessage = (err && err.body && err.body.message) || String(err);
        } finally {
            if (expectedToken === this._requestToken) this.isLoading = false;
        }
    }

    async handleSuggestionAction(evt) {
        const action = evt.currentTarget.dataset.action;
        if (action === 'CHECK_CARRIER') {
            this.activePanel = 'carrier';
            await this.loadCarrier();
        } else if (action === 'CHECK_POLICY') {
            this.activePanel = 'policy';
            await this.loadPolicies();
        }
    }

    handleToggleAfterTransfer(evt) {
        this.onlyAfterTransfer = evt.target.checked;
    }

    async handleDraftCustomer() {
        await this.generateDraft(this._recordId, 'CUSTOMER_REPLY');
    }

    async handleDraftHandoff() {
        await this.generateDraft(this._recordId, 'INTERNAL_HANDOFF');
    }

    async handlePrepareRowHandoff(evt) {
        const cid = evt.currentTarget.dataset.caseid;
        this.activePanel = 'act';
        await this.generateDraft(cid, 'INTERNAL_HANDOFF');
    }

    async generateDraft(caseId, draftType) {
        const expectedToken = ++this._requestToken;
        this.isLoading = true;
        try {
            const res = await buildDraft({ caseId, draftType });
            if (expectedToken !== this._requestToken) return;
            this.draftResult = res;
        } catch (err) {
            if (expectedToken !== this._requestToken) return;
            this.errorMessage = (err && err.body && err.body.message) || String(err);
        } finally {
            if (expectedToken === this._requestToken) this.isLoading = false;
        }
    }

    handleTaskSubject(evt) { this.taskSubject = evt.detail.value; }
    handleTaskDate(evt) { this.taskDueDate = evt.detail.value; }
    handleTaskDesc(evt) { this.taskDescription = evt.detail.value; }
    handleRequestTaskConfirm() { this.showTaskConfirm = true; }
    handleCancelTask() {
        this.showTaskConfirm = false;
        this.taskResult = {
            success: true,
            created: false,
            alreadyExisted: false,
            message: 'Task creation cancelled. Zero Tasks created.'
        };
    }

    async handleConfirmCreateTask() {
        const expectedToken = ++this._requestToken;
        const expectedId = this._recordId;
        this.isLoading = true;
        try {
            const res = await createConfirmedFollowUpTask({
                caseId: expectedId,
                subject: this.taskSubject,
                description: this.taskDescription,
                activityDateIso: this.taskDueDate,
                idempotencyKey: this.computedIdempotencyKey,
                confirmed: true
            });
            if (expectedToken !== this._requestToken || expectedId !== this._recordId) return;
            this.taskResult = res;
            this.showTaskConfirm = false;
        } catch (err) {
            if (expectedToken !== this._requestToken) return;
            this.errorMessage = (err && err.body && err.body.message) || String(err);
        } finally {
            if (expectedToken === this._requestToken) this.isLoading = false;
        }
    }

    handleShiftScopeChange(evt) {
        this.shiftScope = evt.detail.value;
        this.loadShiftReview(false);
    }

    handleRefreshShiftReview() {
        this.loadShiftReview(true);
    }

    handleOpenSource(evt) {
        const id = evt.currentTarget.dataset.id;
        if (!id) return;
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: id, actionName: 'view' }
        });
    }
}
