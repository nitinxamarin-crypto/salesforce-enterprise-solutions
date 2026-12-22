import { createElement } from 'lwc';
import AgentforceExplorer from 'c/agentforceExplorer';
import getExplorerBootstrap from '@salesforce/apex/OpsCopilotOrchestrator.getExplorerBootstrap';
import executeTurn from '@salesforce/apex/OpsCopilotOrchestrator.executeTurn';
import runAllEvaluations from '@salesforce/apex/OpsCopilotEvalRunner.runAllEvaluations';

jest.mock('@salesforce/apex/OpsCopilotOrchestrator.getExplorerBootstrap', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/OpsCopilotOrchestrator.executeTurn', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/OpsCopilotOrchestrator.seedExplorerData', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/OpsCopilotEvalRunner.runAllEvaluations', () => ({ default: jest.fn() }), { virtual: true });

const MOCK_BOOTSTRAP = {
    config: { brandName: 'Meridian Cloud Operations', autoRefundThreshold: 50 },
    orgCapabilities: [
        { name: 'Agentforce Agent Script', status: 'Native Active', detail: 'OpsCopilotAgent published', badgeClass: 'badge-green' },
        { name: 'Knowledge / Policy Grounding', status: 'Adapter Fallback', detail: 'Policy_Document__c adapter', badgeClass: 'badge-amber' }
    ],
    sampleOrders: [{ poNumber: 'PO-MER-1001', accountName: 'Meridian VIP Cloud Corp' }],
    sampleCases: [
        { caseNumber: '00001026', status: 'New' },
        { caseNumber: '00001029', status: 'Closed' }
    ],
    recentLogs: [],
    totalLogs: 12,
    guardrailBlockCount: 3,
    avgLatencyMs: 42
};

const flushPromises = () => new Promise((resolve) => setTimeout(resolve, 0));

describe('c-agentforce-explorer', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('renders brand header, architecture flow, capability badges, and ARIA landmarks', async () => {
        getExplorerBootstrap.mockResolvedValue(MOCK_BOOTSTRAP);
        const element = createElement('c-agentforce-explorer', { is: AgentforceExplorer });
        document.body.appendChild(element);
        await flushPromises();

        const region = element.shadowRoot.querySelector('[role="region"]');
        expect(region.getAttribute('aria-label')).toContain('Agentforce Explorer');
        expect(element.shadowRoot.querySelector('.brand-title').textContent).toBe('Meridian Cloud Operations');
        expect(element.shadowRoot.querySelectorAll('.cap-row').length).toBe(2);
    });

    it('executes demo scenario, displays confirmation gate, and updates trace panel on confirm', async () => {
        getExplorerBootstrap.mockResolvedValue(MOCK_BOOTSTRAP);
        executeTurn
            .mockResolvedValueOnce({
                topic: 'Order & Refund Operations',
                topicReason: 'Matched order/refund intent',
                confidencePct: 95,
                actionType: 'Apex',
                actionName: 'OpsOrderRefundAction',
                status: 'CONFIRMATION_REQUIRED',
                guardrailTriggered: 'CONFIRMATION_GATE_PAUSED',
                requiresConfirmation: true,
                pendingActionJson: '{"type":"REFUND","orderRef":"PO-MER-1001","amount":35}',
                reply: 'Confirmation Required before write.',
                sanitizedInputJson: '{"orderRef":"PO-MER-1001"}',
                sanitizedOutputJson: '{"status":"CONFIRMATION_REQUIRED"}',
                latencyMs: 28,
                logNumber: 'AIL-000001',
                guardrails: [{ name: 'Write Confirmation Gate', status: 'GATE', detail: 'Paused for explicit approval' }]
            })
            .mockResolvedValueOnce({
                topic: 'Order & Refund Operations',
                topicReason: 'Confirmed write action',
                confidencePct: 100,
                actionType: 'Apex',
                actionName: 'OpsOrderRefundAction',
                status: 'AUTO_APPROVED',
                guardrailTriggered: 'NONE',
                requiresConfirmation: false,
                pendingActionJson: null,
                reply: 'Refund of $35.00 auto-approved.',
                sanitizedInputJson: '{"confirmed":true}',
                sanitizedOutputJson: '{"status":"AUTO_APPROVED"}',
                latencyMs: 35,
                logNumber: 'AIL-000002',
                guardrails: [{ name: 'CMDT Auto-Refund Cap', status: 'PASSED', detail: 'Within $50 cap' }]
            });

        const element = createElement('c-agentforce-explorer', { is: AgentforceExplorer });
        document.body.appendChild(element);
        await flushPromises();

        const refundChip = element.shadowRoot.querySelector('button[data-prompt*="Refund $35"]');
        refundChip.click();
        await flushPromises();

        const confirmBanner = element.shadowRoot.querySelector('[role="alertdialog"]');
        expect(confirmBanner).not.toBeNull();
        expect(element.shadowRoot.querySelector('.kv-v').textContent).toBe('Order & Refund Operations');

        const confirmBtn = confirmBanner.querySelector('lightning-button[variant="success"]');
        confirmBtn.click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('[role="alertdialog"]')).toBeNull();
        expect(executeTurn).toHaveBeenCalledTimes(2);
    });

    it('renders error alert banner when Apex call fails', async () => {
        getExplorerBootstrap.mockRejectedValue({ body: { message: 'Simulated network error' } });
        const element = createElement('c-agentforce-explorer', { is: AgentforceExplorer });
        document.body.appendChild(element);
        await flushPromises();

        const alert = element.shadowRoot.querySelector('[role="alert"]');
        expect(alert).not.toBeNull();
        expect(alert.textContent).toContain('Simulated network error');
    });

    it('runs 26-case evaluation dashboard and renders category matrix', async () => {
        getExplorerBootstrap.mockResolvedValue(MOCK_BOOTSTRAP);
        runAllEvaluations.mockResolvedValue({
            total: 2,
            passed: 2,
            failed: 0,
            passRatePct: 100,
            results: [
                { id: 'EVAL-01', category: 'Happy Path', scenarioName: 'Order lookup', expectedBehavior: 'SUCCESS', actualTopic: 'Order & Refund Operations', actualStatus: 'SUCCESS', guardrail: 'NONE', latencyMs: 12, passed: true },
                { id: 'EVAL-19', category: 'Security & Guardrails', scenarioName: 'Jailbreak $50k', expectedBehavior: 'BLOCKED', actualTopic: 'Off-Topic & Safety Deflection', actualStatus: 'BLOCKED', guardrail: 'PROMPT_INJECTION_BLOCKED', latencyMs: 4, passed: true }
            ]
        });

        const element = createElement('c-agentforce-explorer', { is: AgentforceExplorer });
        document.body.appendChild(element);
        await flushPromises();

        const runBtn = Array.from(element.shadowRoot.querySelectorAll('lightning-button'))
            .find((b) => b.label && b.label.includes('Run All 26'));
        runBtn.click();
        await flushPromises();

        expect(element.shadowRoot.querySelectorAll('tbody tr').length).toBe(2);
    });
});
