import { LightningElement, api } from 'lwc';

/**
 * Response-driven Custom Lightning Type renderer for `c__serviceExplorerResult`.
 * Renders across both `enhancedWebChat` (Enhanced Chat v2) and `lightningDesktopGenAi` (Lightning Employee Agent).
 *
 * Layout is driven purely by the validated response structure (`outcomeType`, item count,
 * carrier presence, dated timeline presence) — never by keyword matching the user's question.
 */
export default class ServiceExplorerCard extends LightningElement {
    @api value;
    @api configuration;

    get data() {
        return this.value || {};
    }

    get ariaRegionLabel() {
        return this.data.heading || 'Service Data Explorer result';
    }

    get heading() {
        return this.data.heading || 'Service Records';
    }

    get summary() {
        return this.data.summary || '';
    }

    get itemsRaw() {
        return Array.isArray(this.data.items) ? this.data.items : [];
    }

    get hasItems() {
        return this.itemsRaw.length > 0;
    }

    get isMultiItem() {
        return this.itemsRaw.length > 1;
    }

    get displayedCount() {
        return this.data.displayedCount || this.itemsRaw.length;
    }

    get isTruncated() {
        return this.data.truncated === true;
    }

    get countLabel() {
        const n = this.itemsRaw.length;
        if (this.isTruncated) {
            return `${n} shown (limited)`;
        }
        return n === 1 ? '1 record' : `${n} records`;
    }

    get hasPartialWarning() {
        return this.data.hasPartialWarning === true && Boolean(this.data.partialWarningMessage);
    }

    get partialWarningMessage() {
        return this.data.partialWarningMessage || '';
    }

    get isConversationalOutcome() {
        const o = this.data.outcomeType;
        return !this.hasItems || o === 'CLARIFICATION' || o === 'EMPTY' || o === 'UNAUTHORIZED';
    }

    get conversationalMessage() {
        return this.data.clarificationPrompt || this.data.summary || this.data.textFallback || 'No matching records were found.';
    }

    get clarificationOptionsList() {
        const opts = Array.isArray(this.data.clarificationOptions) ? this.data.clarificationOptions : [];
        return opts.map((label, idx) => ({ key: `opt-${idx}`, label }));
    }

    get hasClarificationOptions() {
        return this.clarificationOptionsList.length > 0;
    }

    /**
     * Detect Enhanced Chat v2 sendTextMessage utility safely so Lightning Employee Agent
     * never depends on a web-chat-only API.
     */
    get canSendMessage() {
        return Boolean(this.configuration?.util && typeof this.configuration.util.sendTextMessage === 'function');
    }

    get normalizedItems() {
        return this.itemsRaw.map((item, idx) => {
            const pos = item.position || idx + 1;
            const facts = Array.isArray(item.facts) ? item.facts : [];
            const timeline = Array.isArray(item.timeline) ? item.timeline : [];
            const isCarrierUnavailable = item.carrierOutcome === 'UNAVAILABLE' || item.carrierOutcome === 'NO_MATCH';

            return {
                ...item,
                key: `item-${pos}-${item.publicRef || idx}`,
                position: pos,
                positionAria: `Result number ${pos}`,
                crmBadgeClass: this.badgeClassFor(item.crmStatusVariant),
                carrierBadgeClass: this.badgeClassFor(item.carrierStatusVariant),
                carrierSourceLabel: item.isSimulatedCarrier ? 'Carrier (Simulated)' : 'Carrier',
                carrierPanelClass: isCarrierUnavailable ? 'csde-carrier-box csde-carrier-box-warn' : 'csde-carrier-box',
                isCarrierUnavailable,
                hasFacts: facts.length > 0,
                factsList: facts.map((f, fIdx) => ({ ...f, key: `f-${pos}-${fIdx}` })),
                hasTimeline: timeline.length > 0,
                timelineList: timeline.map((ev, tIdx) => ({
                    ...ev,
                    key: `tl-${pos}-${tIdx}`,
                    dotClass: ev.isEstimated ? 'csde-tl-dot csde-tl-dot-est' : 'csde-tl-dot'
                })),
                showFollowUpButton: this.canSendMessage && Boolean(item.followUpLabel && item.followUpPrompt)
            };
        });
    }

    badgeClassFor(variant) {
        if (variant === 'success') return 'csde-badge csde-badge-success';
        if (variant === 'warning') return 'csde-badge csde-badge-warn';
        if (variant === 'info') return 'csde-badge csde-badge-info';
        return 'csde-badge csde-badge-neutral';
    }

    handleSendFollowUp(event) {
        const prompt = event.currentTarget?.dataset?.prompt;
        if (prompt && this.canSendMessage) {
            this.configuration.util.sendTextMessage(prompt).catch(() => {
                // Silent fallback: user can type the same request directly in chat.
            });
        }
    }
}
