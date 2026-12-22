# Lead Delivery Assurance

**A reliable lead-intake, duplicate-protection, and automatic recovery pipeline for digital marketing agencies and lead-driven businesses.**

![Version](https://img.shields.io/badge/version-V1-blue)
![Orchestration](https://img.shields.io/badge/orchestration-n8n-EA4B71?logo=n8n&logoColor=white)
![Database](https://img.shields.io/badge/database-Supabase%20%2F%20PostgreSQL-3ECF8E?logo=supabase&logoColor=white)
![Destination](https://img.shields.io/badge/demo%20destination-Google%20Sheets-34A853?logo=googlesheets&logoColor=white)
![Alerts](https://img.shields.io/badge/alerts-Telegram-26A5E4?logo=telegram&logoColor=white)

> **Our Promise:** Every lead accepted by the system is tracked through delivery, or recorded as a visible failure that can be investigated and safely recovered.

---

## Table of Contents

- [Why This Exists (Plain-English Overview)](#why-this-exists-plain-english-overview)
- [How It Works at a Glance](#how-it-works-at-a-glance)
- [What You Get (Key Benefits)](#what-you-get-key-benefits)
- [Lead Lifecycle Statuses](#lead-lifecycle-statuses)
- [Real-Time Operational Alerts](#real-time-operational-alerts)
- [Technical Architecture](#technical-architecture)
  - [Workflow A — Lead Intake & Delivery](#workflow-a--lead-intake--delivery)
  - [Workflow B — Retry & Recovery Engine](#workflow-b--retry--recovery-engine)
  - [Retry Schedule & Stuck-Event Recovery](#retry-schedule--stuck-event-recovery)
- [API Contract (Webhook Specification)](#api-contract-webhook-specification)
- [Database & Identity Design](#database--identity-design)
- [Repository Contents](#repository-contents)
- [Quick Start & Setup Guide](#quick-start--setup-guide)
- [Verification Tests](#verification-tests)
- [Security & Access Control](#security--access-control)
- [Honest Boundaries & Known Limitations](#honest-boundaries--known-limitations)
- [Plain-English Glossary](#plain-english-glossary)

---

## Why This Exists (Plain-English Overview)

Digital marketing agencies spend heavily to generate leads from ads, landing pages, and web forms—then connect those leads to CRMs or spreadsheets using simple point-to-point automations. When something goes wrong behind the scenes, leads can quietly disappear, get duplicated, or sit unnoticed until a client complains.

**Lead Delivery Assurance** sits between your lead source and your client's destination (CRM or spreadsheet) like a safety net with a permanent receipt book:

| Without Lead Delivery Assurance | With Lead Delivery Assurance |
| --- | --- |
| A temporary outage or expired login can silently drop a lead | Every valid lead is **saved in a permanent database first**, before delivery is attempted |
| Ad platforms retrying a webhook create messy duplicate rows | **Database-level duplicate blocking** stops repeat events before they reach the destination |
| Bad or incomplete form data breaks the automation quietly | Invalid payloads are **rejected cleanly, logged, and flagged** immediately |
| When delivery fails, nobody knows until the client asks | **Automatic retries with backoff** recover temporary outages; exhausted leads trigger an alert |
| Crashed workflows leave leads stranded mid-flight | A background watcher **detects stuck leads after 5 minutes** and safely re-queues them |
| No clear audit trail of what arrived or what failed | Every event has a **complete record**: original payload, status, retry count, error, and timestamps |

### Built For

- Digital marketing and performance marketing agencies managing lead flows for multiple clients
- Real estate and high-ticket service businesses relying on web forms and paid ads
- Operations teams that need visibility, accountability, and safe recovery across lead integrations

---

## How It Works at a Glance

```mermaid
flowchart LR
    A["Lead Source (Ads, Forms, CRM)"] --> B["Secure Webhook"]
    B --> C{"Valid Data?"}
    C -- "No" --> D["Reject (400), Log & Alert"]
    C -- "Yes" --> E[("Permanent Ledger (PostgreSQL)")]
    E -- "Already Seen" --> F["Block Duplicate (200)"]
    E -- "New Lead" --> G["Accept (202) & Deliver"]
    G -- "Delivered" --> H["Client Destination (Sheets / CRM)"]
    G -- "Temporary Failure" --> I["Wait & Auto-Retry (Workflow B)"]
    I -- "Recovered" --> H
    I -- "Retries Exhausted" --> J["Telegram Alert for Human Review"]
```

1. **Receive & Check** — A lead arrives at a password-protected webhook and is validated and cleaned up (phone numbers stripped to digits, emails lowercased).
2. **Record First** — Before sending anything downstream, the system saves the lead in a secure PostgreSQL database (hosted on Supabase). If the exact same event arrived before, it is safely blocked.
3. **Deliver Safely** — The lead is written to the destination using a unique matching key (`event_key`), updating the existing row instead of blindly adding duplicates.
4. **Recover Automatically** — Every minute, a second workflow checks for failed deliveries ready for retry and any leads stuck mid-processing for more than 5 minutes, re-running them safely.
5. **Alert Humans Only When Needed** — Telegram notifications keep your team informed about rejected leads, database outages, delivery failures, recoveries, and leads that need manual review.

---

## What You Get (Key Benefits)

- **Durable First, Deliver Second** — Accepted leads are never held only in memory; they are written to PostgreSQL before returning HTTP `202 Accepted`.
- **Two-Layer Duplicate Protection** — Unique database constraints block duplicate incoming events, while key-based upsert (`appendOrUpdate` on `event_key`) prevents duplicate rows during retries.
- **Hands-Off Recovery** — Failed deliveries are retried automatically with progressive backoff (up to `max_retries`, defaulting to `3`), and stalled runs are reclaimed after 5 minutes.
- **Concurrency-Safe Processing** — PostgreSQL row locking (`FOR UPDATE SKIP LOCKED`) ensures simultaneous recovery runs never claim or double-process the same lead.
- **Full Auditability** — Every accepted lead preserves its exact incoming JSON (`raw_payload`), delivery timestamps, attempt counter, and truncated error reason (up to 1,000 characters).
- **Ready-to-Adapt Destination** — Ships with Google Sheets (`Client_CRM_Demo_Leads`) as a working demo destination so clients can see the full flow immediately, ready to swap for a CRM API.
- **No Secrets in Source Control** — Exported workflows exclude credentials and use placeholder Telegram chat IDs.

---

## Lead Lifecycle Statuses

The PostgreSQL table (`public.lead_events`) defines six explicit states:

| Status | Plain-English Meaning | What Happens Next |
| --- | --- | --- |
| `queued` | Accepted and waiting to be picked up | Reserved by the schema default for queued intake modes |
| `processing` | Delivery is currently being attempted | Moves to `delivered`, `retry_wait`, or `needs_attention`; reclaimed if stuck for >5 minutes |
| `delivered` | Confirmed written to the destination | Complete — timestamp saved in `delivered_at` |
| `retry_wait` | Delivery failed, eligible for another try | Automatically claimed by Workflow B when `next_retry_at` is reached |
| `needs_attention` | Automatic retries exhausted (or stuck after final retry) | Escalated via Telegram for manual investigation |
| `rejected` | Payload failed validation checks | Logged for review (when `source_key` and `source_event_id` are present) and alerted |

> **Note:** While the database schema includes `queued` as the default value and allows all six statuses, Workflow A currently inserts newly accepted leads directly as `processing` so immediate delivery begins right after responding `202 Accepted`.

---

## Real-Time Operational Alerts

Both workflows send HTML-formatted operational alerts to your configured Telegram chat so issues are spotted immediately—not days later:

| Workflow | Alert Name | When It Fires |
| --- | --- | --- |
| A | **Lead Rejected** | Incoming webhook payload fails validation |
| A | **CRITICAL: Ledger Insert Failed** | Supabase/PostgreSQL cannot store a valid incoming lead (sender receives HTTP `500`) |
| A | **Lead Delivery Failed (Queued for Retry)** | Initial delivery to Google Sheets fails and is scheduled for retry (or escalated) |
| A | **CRITICAL: Ledger Update Failed** | Destination step finished, but updating the status in PostgreSQL failed |
| B | **CRITICAL: Claim Retries Failed** | Recovery workflow could not query due retries from PostgreSQL |
| B | **Lead Recovered & Delivered** | A previously failed lead succeeded on a retry attempt |
| B | **ACTION REQUIRED: Lead Failed All Retries** | A lead reached `max_retries` and moved to `needs_attention` |
| B | **CRITICAL: Retry Ledger Update Failed** | Retry step finished, but updating the ledger in PostgreSQL failed |
| B | **Stuck Lead Recovered / Exhausted** | A lead stuck in `processing` for >5 minutes was re-queued (or escalated if retries were exhausted) |
| B | **CRITICAL: Stuck Recovery Query Failed** | The stuck-processing check failed against PostgreSQL |

---

## Technical Architecture

**Technology Stack (V1):**

| Component | Role |
| --- | --- |
| **n8n** | Workflow orchestration (2 workflows, 33 total nodes) |
| **Supabase / PostgreSQL** | Durable event ledger, uniqueness enforcement, concurrency control, and RLS security |
| **Google Sheets** | Working demo destination (idempotent upsert on `event_key`) |
| **Telegram Bot API** | Real-time operational alerting channel |

### Workflow A — Lead Intake & Delivery

File: [`01_Lead_Intake_and_Delivery.json`](01_Lead_Intake_and_Delivery.json) (**17 nodes**, webhook-triggered)

```mermaid
flowchart TD
    W["Receive Lead Webhook (POST /lead-intake)"] --> V["Validate & Normalize (Code)"]
    V --> IV{"Is Valid Payload?"}

    IV -- "No" --> R400["Respond 400 Rejected"]
    R400 --> LOG["Log Rejected Event (Postgres)"]
    R400 --> TA_REJ["Telegram: Rejected Alert"]

    IV -- "Yes" --> INS["Insert Event Ledger (Atomic CTE)"]
    INS -- "DB Error" --> R500["Respond 500 Ledger Error"]
    R500 --> TA_DB["Telegram: DB Error Alert"]

    INS -- "OK" --> IDUP{"Is Duplicate?"}
    IDUP -- "Yes" --> R200["Respond 200 Duplicate"]
    IDUP -- "No" --> R202["Respond 202 Accepted"]

    R202 --> GS["Deliver to Google Sheets (Upsert on event_key)"]
    GS -- "Success" --> MD["Mark Event Delivered"]
    MD -- "DB Error" --> TA_UPD["Telegram: Ledger Update Failed"]

    GS -- "Error" --> SR["Schedule Retry in Ledger (+1 min)"]
    SR -- "OK" --> TA_FAIL["Telegram: Delivery Failed Alert"]
    SR -- "DB Error" --> TA_UPD
```

**Key engineering details:**
- **Payload isolation:** Reads only `body` as a plain JSON object—never falls back to the full webhook envelope—so authentication headers and request metadata are never saved in `raw_payload`.
- **Atomic duplicate check:** Uses a single PostgreSQL CTE (`INSERT ... ON CONFLICT (source_key, source_event_id) DO NOTHING RETURNING ...`) paired with `UNION ALL` to deterministically report `is_duplicate: false` or `is_duplicate: true` without race conditions.
- **State-guarded updates:** Delivery success and failure updates filter by `WHERE id = $1::uuid AND status = 'processing'`.
- **Audit logging for invalid leads:** Invalid payloads are returned HTTP `400`, alerted on Telegram, and inserted with `status = 'rejected'` whenever both `source_key` and `source_event_id` are non-blank.

### Workflow B — Retry & Recovery Engine

File: [`02_Lead_Retry_and_Recovery.json`](02_Lead_Retry_and_Recovery.json) (**16 nodes**, runs every 1 minute)

```mermaid
flowchart TD
    T["Schedule Trigger (Every 1 Minute)"] --> C["Claim Due Retries (Batch 10, SKIP LOCKED)"]
    T --> S["Recover Stuck Processing (>5 min, Batch 10)"]

    C -- "DB Error" --> TA_C["Telegram: Claim Retries Failed"]
    C -- "OK" --> HC{"Has Claimed Leads?"}
    HC -- "Yes" --> L["Loop Over Items"]
    L --> RG["Retry Google Sheets Delivery (Upsert)"]

    RG -- "Success" --> MD["Mark Retry Delivered"]
    MD -- "OK" --> TA_REC["Telegram: Lead Recovered"] --> L
    MD -- "DB Error" --> TA_UPD["Telegram: Retry Ledger Update Failed"] --> L

    RG -- "Error" --> HF["Handle Retry Failure (Backoff / Escalate)"]
    HF -- "DB Error" --> TA_UPD
    HF -- "OK" --> NA{"Needs Manual Attention?"}
    NA -- "Yes" --> TA_NA["Telegram: Needs Attention Alert"] --> L
    NA -- "No" --> L

    S -- "DB Error" --> TA_SFAIL["Telegram: Stuck Recovery Failed"]
    S -- "OK" --> HS{"Has Stuck Leads?"}
    HS -- "Yes" --> TA_SREC["Telegram: Stuck Lead Recovered"]
```

**Key engineering details:**
- **Two parallel recovery jobs** run every minute: retrying due `retry_wait` leads and reclaiming `processing` leads older than 5 minutes.
- **Safe batching & locking:** Both queries cap work at `LIMIT 10` ordered oldest-first and use `FOR UPDATE SKIP LOCKED` so overlapping runs cannot double-claim a record.
- **Atomic claim:** `Claim Due Retries` transitions `retry_wait` → `processing`, increments `retry_count`, stamps `processing_started_at = now()`, and clears `next_retry_at` in one SQL statement.
- **Idempotent replay:** Retries use the exact same `event_key` upsert against Google Sheets, updating the existing row if a prior attempt already wrote it before failing.

### Retry Schedule & Stuck-Event Recovery

With the default `max_retries = 3`:

| Step | Trigger | Status After Failure | Next Retry Delay |
| --- | --- | --- | --- |
| Initial delivery (Workflow A) | Immediately after HTTP `202` | `retry_wait` (`retry_count = 0`) | **+1 minute** |
| Retry #1 (Workflow B) | `next_retry_at <= now()` | `retry_wait` (`retry_count = 1`) | **+2 minutes** |
| Retry #2 (Workflow B) | `next_retry_at <= now()` | `retry_wait` (`retry_count = 2`) | **+5 minutes** |
| Retry #3 (Workflow B) | `next_retry_at <= now()` | `needs_attention` (`retry_count = 3`) | None — Telegram alert sent |

> If you raise `max_retries` above `3` for a specific lead or client, subsequent retries automatically use a **+10 minute** backoff until `max_retries` is reached.

**Stuck-processing safeguard:** If a workflow crashes or loses power mid-delivery, any lead left in `processing` for more than **5 minutes** is automatically recovered—moved back to `retry_wait` with `next_retry_at = now()` if retries remain, or escalated to `needs_attention` if retries are exhausted.

---

## API Contract (Webhook Specification)

### Endpoint

```http
POST https://<your-n8n-host>/webhook/lead-intake
Content-Type: application/json
<your-header-name>: <your-webhook-secret>
```

Authentication uses n8n **Header Auth** (`httpHeaderAuth`). Requests without the valid header are rejected before reaching the workflow.

### Request Payload

```json
{
  "source_key": "meta_ads",
  "source_event_id": "evt-001",
  "lead_name": "Aarav Sharma",
  "lead_phone": "+91 98765-43210",
  "lead_email": "Aarav.Sharma@Example.com",
  "campaign": "Q4_Lead_Gen"
}
```

### Validation & Normalization Rules

- Request body must be a plain JSON object (arrays, nulls, or primitives are rejected).
- Only **strings** or **finite numbers** are accepted for field values (objects, arrays, and booleans are rejected).
- **Required fields:** `source_key`, `source_event_id`, `lead_name`.
- **Contact rule:** At least one of `lead_phone` or `lead_email` must be provided.
- **`lead_phone`:** Non-digit characters are stripped (stored as digits only, e.g., `919876543210`). If provided, must contain **10–15 digits**.
- **`lead_email`:** Trimmed and **lowercased**. If provided, must match a basic valid email format (`user@domain.tld`).
- **`campaign`:** Optional, trimmed.
- **`raw_payload`:** Original request `body` JSON object preserved as received.

### HTTP Responses

| Scenario | HTTP Status | Example Response Body |
| --- | --- | --- |
| New valid lead accepted | `202 Accepted` | `{ "status": "accepted", "event_id": "<uuid>", "event_key": "8:meta_ads:evt-001" }` |
| Duplicate event blocked | `200 OK` | `{ "status": "duplicate_blocked", "source_key": "meta_ads", "source_event_id": "evt-001" }` |
| Invalid payload | `400 Bad Request` | `{ "status": "rejected", "errors": "Missing lead_name; Invalid lead_email format" }` |
| Database unavailable | `500 Internal Server Error` | `{ "status": "error", "message": "Event ledger unavailable. Retry later." }` |

---

## Database & Identity Design

Schema file: [`lead_events.sql`](lead_events.sql)

### Table: `public.lead_events`

| Column | Type | Purpose |
| --- | --- | --- |
| `id` | `UUID` (PK) | Internal record ID (`gen_random_uuid()`) |
| `source_key` | `TEXT NOT NULL` | Identifies the lead source (non-blank check) |
| `source_event_id` | `TEXT NOT NULL` | Unique event ID from the source (non-blank check) |
| `event_key` | `TEXT` (generated) | Length-prefixed unique destination key: `length(source_key) \|\| ':' \|\| source_key \|\| ':' \|\| source_event_id` |
| `status` | `TEXT NOT NULL` | Enforced 6-state lifecycle (defaults to `'queued'`) |
| `lead_name` | `TEXT` | Normalized lead name |
| `lead_phone` | `TEXT` | Normalized digits-only phone number |
| `lead_email` | `TEXT` | Normalized lowercase email address |
| `campaign` | `TEXT` | Optional marketing campaign identifier |
| `raw_payload` | `JSONB NOT NULL` | Original incoming webhook JSON body |
| `retry_count` | `INTEGER NOT NULL` | Retry attempts claimed so far (default `0`, `>= 0`) |
| `max_retries` | `INTEGER NOT NULL` | Maximum retry attempts allowed (default `3`, `>= 0`) |
| `next_retry_at` | `TIMESTAMPTZ` | Earliest time Workflow B may claim the next retry |
| `processing_started_at` | `TIMESTAMPTZ` | Used to detect stuck `processing` records (>5 min) |
| `delivered_at` | `TIMESTAMPTZ` | Timestamp when destination delivery succeeded |
| `last_error` | `TEXT` | Most recent failure or recovery reason |
| `created_at` | `TIMESTAMPTZ NOT NULL` | Record creation time |
| `updated_at` | `TIMESTAMPTZ NOT NULL` | Auto-updated on every change via trigger |

### Why the Length-Prefixed `event_key` Matters

Simple concatenation like `source_key + ':' + source_event_id` can collide when identifiers contain colons (for example, `a:b` + `c` vs. `a` + `b:c`). Prefixing with the length of `source_key` makes the key completely unambiguous:

- `source_key = "meta_ads"`, `source_event_id = "evt-001"` → **`8:meta_ads:evt-001`**
- Enforced by **two** unique constraints: `uq_source_event` on `(source_key, source_event_id)` and `uq_event_key` on `(event_key)`.

### Additional Safeguards in `lead_events.sql`

- **Recovery index:** `idx_lead_events_recovery` on `(status, next_retry_at, processing_started_at)` keeps minute-by-minute recovery queries fast.
- **Automatic timestamps:** `trg_lead_events_updated_at` invokes `public.set_updated_at()` before every `UPDATE`.
- **Locked-down access:** Row Level Security (RLS) is enabled; all permissions are revoked from `anon` and `authenticated` (and function execution revoked from `PUBLIC`, `anon`, and `authenticated`), while `service_role` receives table access for backend use.

---

## Repository Contents

```text
lead-delivery-assurance/
├── README.md                          # Project overview, architecture, and setup guide
├── 01_Lead_Intake_and_Delivery.json   # Workflow A (n8n export, 17 nodes)
├── 02_Lead_Retry_and_Recovery.json    # Workflow B (n8n export, 16 nodes)
└── lead_events.sql                    # Supabase / PostgreSQL schema, index, trigger & RLS
```

---

## Quick Start & Setup Guide

### Prerequisites

- A **Supabase** project (or PostgreSQL database supporting `gen_random_uuid()` and `TIMESTAMPTZ`)
- An **n8n** instance (self-hosted or cloud)
- A **Google account** with a Google Sheet for the demo destination
- A **Telegram Bot** token and your target **Chat ID**

### Step 1 — Create the Database Ledger

1. Open your Supabase SQL Editor (or PostgreSQL client).
2. Run [`lead_events.sql`](lead_events.sql).
3. Confirm `public.lead_events` exists with RLS enabled and the `uq_source_event`, `uq_event_key`, and `idx_lead_events_recovery` objects created.

### Step 2 — Prepare the Demo Google Sheet

Create a Google Sheet with a tab named **`Leads`** and the following exact header row:

```text
event_key | source_key | lead_name | lead_phone | lead_email | campaign | delivered_at | delivery_status
```

> `event_key` is used as the matching column for upsert (`appendOrUpdate`).

### Step 3 — Configure Credentials in n8n

Create these four credentials in n8n:

1. **Header Auth** (`httpHeaderAuth`) — Choose a header name (e.g., `x-webhook-secret`) and a strong private secret value.
2. **Postgres** (`postgres`) — Connect to your Supabase database (e.g., via Session Pooler) with **SSL certificate verification enabled**.
3. **Google Sheets OAuth2** (`googleSheetsOAuth2Api`) — Authorize access to your destination spreadsheet. Note: Google Cloud OAuth apps left in **"Testing"** mode expire refresh tokens every **7 days**, so production Google Sheets deployments should publish the OAuth consent screen or use a Service Account.
4. **Telegram API** (`telegramApi`) — Paste your Bot token from `@BotFather`.

### Step 4 — Import & Personalize Both Workflows

1. Import [`01_Lead_Intake_and_Delivery.json`](01_Lead_Intake_and_Delivery.json) and [`02_Lead_Retry_and_Recovery.json`](02_Lead_Retry_and_Recovery.json) into n8n.
2. Re-link each node's credential to the credentials you created in Step 3.
3. In **every Telegram node** across both workflows, replace the placeholder:
   `"Please enter your Telegram chat ID here"` with your real Telegram chat ID.
4. In both Google Sheets nodes (**`Deliver to Google Sheets`** in Workflow A and **`Retry Google Sheets Delivery`** in Workflow B), point the spreadsheet and sheet tab to **your own** Google Sheet (the exports reference the demo sheet `Client_CRM_Demo_Leads` / tab `Leads`).
5. Save and **activate** both workflows.

> **Important:** After importing, confirm on your n8n version that responding via `Respond 202 Accepted` does not interrupt execution of the downstream `Deliver to Google Sheets` branch.

---

## Verification Tests

Replace the URL, header name, and secret with your own values.

### 1. Valid Lead (Expect HTTP `202` + 1 DB Row + 1 Sheet Row)

```bash
curl -i -X POST "https://<your-n8n-host>/webhook/lead-intake" \
  -H "Content-Type: application/json" \
  -H "x-webhook-secret: <your-secret>" \
  -d '{
    "source_key": "meta_ads",
    "source_event_id": "test-001",
    "lead_name": "Aarav Sharma",
    "lead_phone": "+91 98765-43210",
    "lead_email": "Aarav@Example.com",
    "campaign": "Demo_Campaign"
  }'
```

### 2. Duplicate Lead (Expect HTTP `200` + No Extra Row)

Re-run the exact same command above. Expected response: `status: "duplicate_blocked"`. Confirm `public.lead_events` and the Google Sheet still contain only **one** record for `8:meta_ads:test-001`.

### 3. Invalid Payload (Expect HTTP `400` + Rejection Log + Telegram Alert)

```bash
curl -i -X POST "https://<your-n8n-host>/webhook/lead-intake" \
  -H "Content-Type: application/json" \
  -H "x-webhook-secret: <your-secret>" \
  -d '{
    "source_key": "meta_ads",
    "source_event_id": "test-bad-001"
  }'
```

### 4. Unauthenticated Request (Expect HTTP `401` / `403`)

Send a request without the `x-webhook-secret` header and confirm it is blocked.

### 5. Failure & Auto-Recovery Test

1. Temporarily break access to the destination sheet (or point to an invalid tab).
2. Send a new valid event (`test-recover-001`). Confirm the lead stays in `public.lead_events` with `status = 'retry_wait'` and a Telegram failure alert arrives.
3. Restore destination access.
4. Wait for Workflow B's next eligible cycle (1–5 minutes depending on retry count). Confirm the row appears **once** in the sheet, status becomes `delivered`, and a Telegram recovery alert arrives.

---

## Security & Access Control

- **Authenticated intake:** Webhook requires Header Auth (`httpHeaderAuth`).
- **Sanitized event storage:** Only the JSON `body` object is validated and saved in `raw_payload`, keeping auth headers out of the database.
- **Database least privilege:** RLS is enabled on `public.lead_events`, direct access is revoked from `anon` and `authenticated`, and `set_updated_at()` execution is revoked from `PUBLIC`, `anon`, and `authenticated`.
- **Encrypted connections:** Configure verified SSL on the PostgreSQL connection rather than disabling certificate verification.
- **No secrets committed:** All Telegram `chatId` values are scrubbed to placeholders, and credentials live exclusively inside n8n's credential store.

> **Production reminder:** Always provision separate Supabase projects, credentials, webhook secrets, and alert channels per client. Avoid putting sensitive personal data inside Telegram alert messages where unnecessary.

---

## Honest Boundaries & Known Limitations

We believe in being completely transparent with clients about what this system guarantees—and what it does not:

1. **Scope starts at webhook arrival:** This system tracks and protects every event received by the intake webhook. It cannot recover leads that an ad platform or website failed to send unless separate source-side reconciliation is added.
2. **External APIs are not magically "exactly-once":** PostgreSQL guarantees uniqueness inside our ledger. Preventing duplicate records in a destination depends on that destination supporting key-based upsert (`event_key`) or idempotency keys.
3. **Unknown write outcomes:** If a destination accepts a request but drops the network response, retrying safely requires checking destination state or relying on an idempotent upsert (never replay blindly on non-idempotent APIs).
4. **Database outages pause acceptance:** If PostgreSQL is unavailable, the webhook intentionally returns HTTP `500` so the sender knows the lead was **not** durably accepted and should retry.
5. **Demo vs. production destination:** Google Sheets is used here as a transparent V1 demonstration destination. High-volume or complex CRM deployments should use the destination CRM's tested field mapping, rate-limit handling, and error classification.
6. **Alerting is not the source of truth:** Telegram is used strictly for notifications. The PostgreSQL table `public.lead_events` is the authoritative record.

---

## Plain-English Glossary

| Term | Simple Explanation |
| --- | --- |
| **Webhook** | An automated message sent over the internet whenever a new lead is submitted |
| **Payload** | The lead details (name, phone, email, campaign) carried inside that message |
| **Event Ledger** | The permanent database table (`public.lead_events`) recording every lead and its status |
| **Idempotency** | The ability to repeat an action safely without creating duplicate records |
| **Upsert** | "Update if it already exists, otherwise insert" — prevents duplicate destination rows |
| **Backoff** | Waiting progressively longer between retries (`1m → 2m → 5m`) to avoid hammering a struggling service |
| **Row Level Security (RLS)** | Database protection restricting who can read or modify records |
| **HTTP `202 Accepted`** | Confirmation that the lead is safely saved and queued for delivery |
