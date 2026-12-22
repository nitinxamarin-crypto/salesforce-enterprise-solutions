import { LightningElement, track } from 'lwc';
import answerNaturalQuestion from '@salesforce/apex/AmaDynamicAnalyticsService.answerNaturalQuestion';

export default class AmaUtilityLauncher extends LightningElement {
    @track questionText = '';
    @track messages = [];
    @track isLoading = false;
    _seq = 0;

    get hasMessages() {
        return this.messages.length > 0;
    }

    get isSendDisabled() {
        return this.isLoading || !this.questionText || !this.questionText.trim();
    }

    handleQuestionChange(evt) {
        this.questionText = evt.detail.value;
    }

    handleKeyUp(evt) {
        if (evt.key === 'Enter' && !this.isSendDisabled) {
            this.handleSend();
        }
    }

    async handleSend() {
        const q = (this.questionText || '').trim();
        if (!q || this.isLoading) return;

        this.messages = [
            ...this.messages,
            { id: `u-${++this._seq}`, isUser: true, text: q }
        ];
        this.questionText = '';
        this.isLoading = true;

        try {
            const res = await answerNaturalQuestion({ question: q });
            const viewType = res && res.viewType ? res.viewType : 'text';
            this.messages = [
                ...this.messages,
                {
                    id: `a-${++this._seq}`,
                    isUser: false,
                    summary: (res && res.summary) || '',
                    payload: res ? res.payload : null,
                    isTable: viewType === 'table',
                    isKpi: viewType === 'kpi',
                    isChart: viewType === 'chart',
                    isSpotlight: viewType === 'spotlight',
                    isTimeline: viewType === 'timeline'
                }
            ];
        } catch (err) {
            const msg = (err && err.body && err.body.message) || String(err);
            this.messages = [
                ...this.messages,
                {
                    id: `a-${++this._seq}`,
                    isUser: false,
                    summary: `Error: ${msg}`
                }
            ];
        } finally {
            this.isLoading = false;
        }
    }
}
