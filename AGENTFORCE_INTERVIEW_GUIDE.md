# Agentforce Servicing Agent POC — FDE Interview Playbook

This project is a working Salesforce POC deployed to your personal org (`AgentForceProd`) and paired with a ready-to-publish **Agentforce Agent Script** (`agentforce-bundle/ServicingAgent/ServicingAgent.agent`) built around your interview's **"The Servicing Agent"** scenario.

---

## 1. How to Demo This Live in 4 Minutes

Open **App Launcher → Servicing Agent Studio** in your org, click **Seed Demo Data** once, then walk through 4 clicks:

1. **Deterministic Fact Lookup (Path A — Apex):** Click *Case Status* chip.
   - *Point out:* Zero LLM hallucination risk. `CaseStatusLookup` normalizes leading zeros, queries `WITH USER_MODE`, and returns the exact Case record.
2. **Employee Agent vs. Service Agent Execution Context (Path A — Flow + Auth Gate):**
   - Keep **Service Agent** selected + **Unverified** → click *Account Overview*. The **Identity Verification Gate** blocks private data because a Service Agent runs as `EinsteinServiceAgent User` (not the customer).
   - Now switch to **Employee Agent** (or toggle **Verified**) → click *Account Overview* again. It executes the real **Autolaunched Flow** (`Get_Customer_Account_Overview`).
   - *Point out:* Employee Agents inherit the logged-in user's Profile, FLS, and Sharing Rules automatically; Service Agents require least-privilege Agent User scoping + explicit OTP or Experience Cloud Credential-Based User Verification.
3. **Grounded Policy RAG + Metadata Filtering (Path B — Hybrid):**
   - Click *Enterprise Refund Policy* with Region = `US` → returns grounded answer with mandatory citation (`[POL-0001 — ...]`).
   - Ask `"What is your GDPR erasure policy?"` with Region = `US` → **Safe Refusal** (no guessing). Switch Region to `EU` → retrieves the EU GDPR policy!
4. **Trust Layer PII Masking + Warm Escalation + Live KPIs:**
   - Click *Summarize Case* → `CaseSummaryAction` masks emails/phones (`[EMAIL_MASKED]`, `[PHONE_MASKED]`) like the Einstein Trust Layer.
   - Click *Billing Dispute → Escalate* → `EscalateToHumanAction` bumps Case Priority to `High`, Status to `Escalated`, and writes an internal handoff `CaseComment` so the human agent has full context (protects AHT & CSAT).
   - Click *Prompt Injection Test* → blocked before LLM inference.
   - Switch to **Tab 2: KPI & Observability Dashboard** → show live Containment Rate, Escalation Rate, Deterministic Path %, Grounded Citation %, and `Agent_Trace__c` telemetry.

---

## 2. 2026 Agentforce Architecture (What Makes You Sound Like an Insider)

Agentforce (GA Feb 2026) uses **Hybrid Reasoning** across a 3-stage pipeline:
1. **Authoring Layer:** Agentforce Builder (Canvas or Script view) + **Agent Script** (`.agent` inside `AiAuthoringBundle`).
2. **Compilation Layer:** Compiles Agent Script into an **Agent Graph** (a serialized state machine).
3. **Runtime Layer:** The **Atlas Reasoning Engine** traverses the Agent Graph on every turn:
   - **Path A — Deterministic Execution (Zero LLM):** Guard clauses, `if/else` routing, Flow/Apex/API actions run as compiled code. Faster, lower Flex Credit cost, 100% auditable.
   - **Path B — Probabilistic LLM Reasoning:** Invoked only where judgment, intent disambiguation, or natural-language synthesis is required (Prompt Templates + Data Cloud RAG).

> **FDE Rule of Thumb:** *"If a decision can be expressed as code, keep it on Path A. Reserve the LLM for judgment, retrieval synthesis, and tone."*

---

## 3. Building Block Decision Matrix

| Building Block | Use When... | Avoid When... | Example in This POC |
|---|---|---|---|
| **Topics & Instructions** | Routing user intent, scoping allowed tools, enforcing escalation rules | Encoding complex multi-step business logic | `ServicingAgent.agent` (6 topics) |
| **Autolaunched Flow** | Standard CRM reads/writes that admins should maintain declaratively | Complex string parsing, bulk normalization, external custom auth | `Get_Customer_Account_Overview` |
| **Apex `@InvocableMethod`** | Normalization, scoring, complex error handling, bulkified queries, external/Snowflake APIs | Simple 2-node record updates | `CaseStatusLookup`, `PolicySearchAction`, `CaseSummaryAction`, `EscalateToHumanAction` |
| **Prompt Template (Flex / Field Gen)** | Summarizing case history, drafting customer replies, tone adaptation | Returning exact statuses, balances, or eligibility thresholds | `CaseSummaryAction` (Prompt + PII Masking pattern) |
| **Data Cloud (Data 360) Zero-Copy + Search Index** | Grounding in **Snowflake** customer/activity history without ETL duplication + semantic vector search over policy PDFs & case notes | Real-time sub-100ms transactional writes | Modeled by `Policy_Document__c` with Region/Product metadata filters |

---

## 4. When to Choose Agentforce vs. Custom Orchestration

- **Choose Agentforce** when:
  - The system of engagement is Salesforce Service Cloud / CRM + Enhanced Messaging / Slack.
  - You need **Data Cloud Zero-Copy** into Snowflake + native **Einstein Trust Layer** (PII masking, toxicity detection, zero data retention, audit trail).
  - Speed to value, admin maintainability (Flows/Topics), and enterprise governance matter most.
- **Choose Custom (LangGraph / Bedrock / OpenAI) — or Hybrid** when:
  - You require custom fine-tuned open-weights models, ultra-low-latency custom voice streaming, or heavy non-CRM compute.
  - Strict regulatory residency mandates all inference stay inside a single customer VPC outside Salesforce.
  - **Enterprise Hybrid Pattern:** Agentforce handles CRM servicing & channels while calling specialized external services or MCP servers for domain-specific compute.

---

## 5. How to Debug & Test Agentforce in Production

1. **Agentforce Builder (Simulate vs. Live Test):**
   - *Simulate Mode:* Safe dry-run without mutating CRM records.
   - *Live Test Mode:* Executes real Flow/Apex actions.
   - Inspect **Interaction Summary** (step timeline), **Trace tab** (millisecond timing bars + the dynamically generated LLM prompt), and **Variables** subtab.
2. **Agentforce DX (VS Code):**
   - **Agent Tracer** tab + raw JSON execution plan (ground truth of every state variable at every step).
3. **Agentforce Studio — Testing Center:**
   - **Turn-by-turn regression suites** (expected topic, expected action, grounded response accuracy).
   - **Multi-turn Conversation Persona Testing** (e.g., *"frustrated customer"*, *"distracted user"*).
   - **Custom LLM-as-a-Judge Evaluators** (e.g., policy citation compliance, politeness rubric 0–5) with historical run comparison before promoting to Production.

---

## 6. Real-World Limitations & How an FDE Mitigates Them

| Limitation | Mitigation |
|---|---|
| **Non-determinism on ambiguous prompts** | Push deterministic rules into Path A (Agent Script logic + Flow/Apex); narrow topic scope and avoid overlapping topic descriptions. |
| **Flex Credit cost creep** | Bypass LLM with deterministic actions for high-volume status checks; monitor cost per resolved contact. |
| **Data freshness lag (Snowflake → Data Cloud / Search Index)** | Use Zero-Copy Federation for Snowflake structured data; trigger incremental index refresh on policy doc publish; keep call transcripts offline for intent mining (not live answers). |
| **Service Agent User over-privileging** | Dedicated least-privilege Permission Set + mandatory OTP or Experience Cloud Credential-Based User Verification before private data actions. |
| **Apex/Flow governor limits** | Bulkify all `@InvocableMethod` actions (`List<Request>`), use `WITH USER_MODE`, and cache/paginate external callouts. |

---

## 7. Tying Design to the Sponsor's KPIs ("The Servicing Agent" Scenario)

- **Primary KPIs:** Containment Rate by intent, Cost per Resolved Contact, CSAT on agent-handled chats.
- **Counter-Metrics (Anti-Gaming):** 7-day Repeat Contact Rate, Escalation Rate, Sampled QA Grounded Accuracy.
- **How our POC moves them:**
  - *Deterministic Case Status + Account Flow* → drives Containment & lowers Cost per Contact.
  - *Metadata-filtered RAG + Mandatory Citations + Safe Refusal* → drives QA Accuracy & lowers 7-day Repeat Contacts.
  - *Warm Handoff (`EscalateToHumanAction`)* → lowers Human AHT & protects CSAT when escalation is needed.
  - *Turn-level Telemetry (`Agent_Trace__c`)* → makes every KPI measurable from Day 1 (Shadow Mode → Pilot → GA).

---

## 8. Publishing the Native Agent Script to a Free Agentforce Developer Edition

Your current `AgentForceProd` (`daknyt-dev-ed`) is a **Developer Edition (Legacy)** org without Agentforce/Data Cloud provisioned. To run the native Agentforce Builder & Testing Center for free (no trial expiration, 150 LLM calls/hr):

1. Sign up at **[developer.salesforce.com/signup](https://developer.salesforce.com/signup)** with a new unique username (e.g. `nitin.agentforce@dev.com`).
2. In Setup, enable **Data Cloud**, **Einstein Generative AI**, and **Agentforce**.
3. Authorize the new org:
   ```bash
   sf org login web --alias AgentForceDE
   ```
4. Deploy this project + copy and publish the Agent Script bundle:
   ```bash
   cp -R agentforce-bundle/ServicingAgent force-app/main/default/aiAuthoringBundles/ServicingAgent
   sf project deploy start --target-org AgentForceDE --source-dir force-app
   sf agent validate authoring-bundle -n ServicingAgent -o AgentForceDE
   sf agent publish authoring-bundle -n ServicingAgent -o AgentForceDE
   ```
