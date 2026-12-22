# Enterprise Servicing Agent — Interview & Architecture Playbook

Use this guide to own every technical and consultative detail of what is deployed in `AgentForceNitin` during your 45-minute 2:1 interview (REG Leader + FDE).

---

## 1. Plain-English Summary of What You Built

You built a working **Hybrid-Reasoning Enterprise Servicing Agent** in Salesforce (`AgentForceNitin`) with two connected layers:

1. **Real Published Agentforce Service Agent (`ServicingAgent`)**
   - Authored in 2026 **Agent Script** (`force-app/main/default/aiAuthoringBundles/ServicingAgent/ServicingAgent.agent`), compiled to an Agent Graph, published, and activated.
   - Runs as a dedicated least-privilege **Agent User** (`servicingagent.nitin.7f3c@agentforce-poc.com`) with `AgentforceServiceAgentUser` + `Servicing_Agent_Admin`, NOT as System Administrator.
   - Has 6 servicing topics (`case_status`, `snowflake_usage`, `credit_eligibility`, `policy_guidance`, `case_summary`, `escalation`) + `off_topic`.

2. **Servicing Agent Control Plane & Debugger (`Servicing_Agent_Studio` LWC Tab)**
   - Calls the **exact same deployed Apex actions and Autolaunched Flow** against real org data.
   - Lets you live-demo **Service Agent vs. Employee Agent**, toggle **production failure modes** (Snowflake timeout, stale data >36h, policy v1/v2 conflict), inspect step-by-step traces, and show **True Containment & Cost Savings KPIs** from `Agent_Trace__c`.
   - *Interview honesty note:* Be explicit that the LWC debugger is an architectural simulator mirroring the Atlas Reasoning Engine using your real backend actions; real runtime traces live in **Agentforce Builder (Interaction Summary / Trace / Variables)** and **VS Code Agent Tracer**.

---

## 2. How to Tie Your Design to Sponsor KPIs (Follow-Up Probe)

When the sponsor says *"reduce cost and improve customer experience,"* push them to commit to a **North Star + Counter-Metrics** (never containment alone, which can be gamed if customers give up):

| KPI | Formula / Definition | How Your Architecture Moves It |
|---|---|---|
| **True Containment Rate** | `(Contained turns − Reopened within 7 days) / Total turns` | Intent-first scoping + deterministic lookups (`CaseStatusLookup`) + grounded citations (`PolicySearchAction`) reduce repeat contacts. |
| **Cost per Resolution** | Agent cost (`~$0.08` deterministic / `~$0.42` hybrid) vs. Human Tier-1 (`~$12.50`) | **Hybrid Reasoning (Path A vs Path B)** keeps status lookups, auth gates, and credit math off the LLM to protect Flex Credits. |
| **Escalation Rate & Warm Handoff AHT** | `% escalated` + human handle time after handoff | `EscalateToHumanAction` bumps Priority=High and logs an internal `CaseComment` summary so customers never repeat themselves. |
| **Grounded Citation & QA Accuracy** | `% answers with verified record/policy source` + weekly sampled QA | Metadata filtering (`Is_Active__c = true`, `Region__c`) + explicit safe refusal on policy conflicts or stale data. |

---

## 3. Key Architectural Decisions to Defend

### A. Hybrid Reasoning: Where Code Ends and the LLM Begins
- **Put in Deterministic Code (Apex / Flow):** Case status lookup, identity verification gate, SLA proration math (`CalculateCreditEligibilityAction`), `$50` autonomous credit cap, and escalation triggers.
- **Put in the LLM / Prompt Template / RAG:** Intent classification, summarizing messy case notes (`CaseSummaryAction` after PII masking), and explaining policy nuance with citations (`PolicySearchAction`).

### B. Flow vs. Apex vs. Prompt Template
- **Autolaunched Flow (`Get_Customer_Account_Overview`):** Simple CRM reads/updates admins should maintain declaratively.
- **Invocable Apex (`CaseStatusLookup`, `CalculateCreditEligibilityAction`, `GetAccountUsageInsightsAction`):** Normalization, financial math, bulkification, adapter pattern, and external REST callouts.
- **Prompt Template + Trust Layer:** Natural language synthesis grounded in retrieved records with PII masked first.

### C. Snowflake Integration Trade-Offs (Adapter Pattern)
You isolated Snowflake behind `SnowflakeDataAdapter` (`MockSnowflakeProvider` ↔ `RestSnowflakeProvider` via Named Credential `callout:Snowflake_SQL_API`) using **parameterized queries against curated Gold views — never free-form LLM text-to-SQL**.
1. **Data Cloud (Data 360) Zero-Copy:** Near real-time federation, no ETL duplication — best when customer already owns Data Cloud.
2. **Snowflake SQL REST API (Named Credential):** Real-time point lookups — watch cold warehouse start latency and compute credit wake-ups.
3. **Scheduled Sync / Curated CRM Cache:** Lowest latency (`<50ms` SOQL) and predictable cost — requires checking `Last_Synced_At__c` watermark and refusing automated credits when stale (>24h).

### D. Employee Agent vs. Service Agent
- **Employee Agent** (internal staff in Lightning/Slack): Runs as the **logged-in user** — automatically respects Profile, FLS, and Sharing Rules.
- **Service Agent** (external customers on Enhanced Messaging): Runs as a dedicated **Agent User** — requires least-privilege permission sets + explicit OTP / Experience Cloud Credential-Based User Verification before exposing private records.

---

## 4. Honest Limitations & How You Debug

- **Limitations to name proactively:** Non-determinism on ambiguous prompts, Flex Credit burn from unnecessary LLM turns, RAG/Data Cloud index freshness lag, deprecated docs poisoning retrieval (your `POL-REFUND-001` v1 vs v2 demo!), Apex/Flow governor limits, and over-permissioned Service Agent Users.
- **How you debug & test in production:**
  1. **Agentforce Builder:** *Simulate* mode (safe, no writes) vs. *Live Test*; inspect **Interaction Summary**, millisecond **Trace** bars, dynamically generated LLM prompt, and **Variables**.
  2. **VS Code Agentforce DX:** **Agent Tracer** raw JSON plan for every state variable at every parse.
  3. **Agentforce Studio Testing Center:** Batch turn-by-turn suites + **multi-turn persona simulations** (e.g., "frustrated customer") + custom LLM-as-a-judge scorers before every release.

---

## 5. 45-Minute Interview Run-of-Show

- **0–5 min:** Discovery framing for *"The Servicing Agent"* — baseline volume/AHT/CSAT/top-10 intents, Phase 1 (Read-Only + Shadow) → Phase 2 (Snowflake + `$50` capped actions) → Phase 3 (Scale + Drift QA).
- **5–12 min (Live Demo — 5 clicks in `Servicing_Agent_Studio`):**
  1. Click **Case Status** (green) → show deterministic Path A, ~30ms, zero LLM hallucination.
  2. Click **Snowflake Usage (Acme)** while **Unverified** → show Service Agent Auth Gate blocking private data. Toggle **Customer Verified ON** (or switch to **Employee Agent**) and click again → live Snowflake watermark + outage spike!
  3. Click **SLA Credit ($50 Cap)** → show deterministic math (`25% × $1,200 = $300`) halting above the `$50` cap instead of letting an LLM approve it.
  4. Check **Policy Conflict (v1 $1k vs v2 $50)** and click **Refund Policy** → show intentional failure mode & safe refusal!
  5. Open **Tab 2 (KPIs)** → show **True Containment Rate (excluding 7-day reopens)** + Cost vs. `$12.50` human baseline.
- **12–28 min:** Deep-dive architecture Q&A (Snowflake trade-offs, security, Agentforce vs. Custom, debugging).
- **28–45 min:** STAR behavioral probes across all 6 competencies.
