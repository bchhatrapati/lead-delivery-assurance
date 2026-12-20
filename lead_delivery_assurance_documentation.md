# Lead Delivery Assurance
## Product Development, Deployment & Operations Handbook

**Document type:** Living product handbook and implementation workbook  
**Product version:** V1  
**Current implementation:** n8n + Supabase (PostgreSQL) + Google Sheets + Telegram  
**Primary purpose:** Build once, understand completely, deploy repeatedly and maintain reliably.

---

# PART 1 — PRODUCT IDENTITY

## 1.1 What are we building?

Lead Delivery Assurance is a managed lead-delivery and recovery pipeline for digital marketing agencies and businesses that receive leads from websites, advertising platforms and other online sources.

It sits between the lead source and the client's destination system.

Its responsibility is to:

1. Receive incoming lead events.
2. Validate and normalise their information.
3. Identify duplicate events.
4. Store accepted events safely.
5. Deliver accepted leads to the client's destination.
6. Record delivery success or failure.
7. Alert the responsible person when something goes wrong.
8. Retry eligible failures without creating duplicate destination records.
9. Provide visibility into the complete delivery history.

### Our exact promise

> Every lead accepted by the system is tracked through delivery, or recorded as a visible failure that can be investigated and safely recovered.

This is our engineering promise. We must not claim that we prevent every possible lead loss before a lead reaches our system, or that we guarantee delivery to every third-party destination regardless of its availability.

## 1.2 The business problem

Agencies connect lead sources to client CRMs, spreadsheets and other destinations using integrations and automation tools.

Problems arise when:

- A webhook is delivered more than once.
- An API becomes unavailable.
- A destination returns HTTP 429 or 5xx errors.
- Credentials expire or access is revoked.
- A workflow crashes during delivery.
- A team has no reliable record of which leads succeeded or failed.
- Nobody notices a broken integration until the client complains.

We are solving the operational reliability problem between lead acceptance and destination delivery.

## 1.3 Who is our initial customer?

**Primary target:** Small and medium-sized digital marketing and lead-generation agencies managing lead pipelines for multiple clients.

Potential future customers:

- Real estate lead-generation businesses.
- High-ticket service businesses.
- Businesses using custom website forms and CRM integrations.
- Agencies maintaining multiple third-party integrations.

We will validate each market through actual conversations and paid pilots. We will not assume that every agency has this problem or will pay for our solution.

---

# PART 2 — PRODUCT SCOPE AND BOUNDARIES

## 2.1 Version 1 technology stack

| Technology | What it does | Why we use it |
|---|---|---|
| n8n | Workflow orchestration | Connects services and executes the automation logic. |
| Supabase / PostgreSQL | Durable event ledger | Stores accepted leads, unique identities, statuses and errors. |
| Google Sheets | Demo destination | Allows us to demonstrate delivery without building a CRM. |
| Telegram Bot API | Operational notifications | Sends alerts when events fail or recover. |

## 2.2 What each technology means

### n8n

An automation platform that connects applications and executes workflows.

In our product, n8n:

- Receives webhooks.
- Validates incoming information.
- Calls PostgreSQL.
- Routes events.
- Writes to destinations.
- Executes retry workflows.
- Sends operational notifications.

**Important:** n8n is the orchestration layer. It is not our permanent source of truth for accepted leads.

### Supabase

A backend platform that provides PostgreSQL database infrastructure.

Our database is the durable record of each accepted lead event.

If n8n restarts, the accepted event should remain in PostgreSQL.

### PostgreSQL

The relational database engine underneath Supabase.

It provides:

- Tables and records.
- Unique constraints.
- Transactions.
- Indexes.
- SQL queries.
- Access permissions.

We use database-level uniqueness rather than relying only on an n8n IF node to prevent duplicates.

### Google Sheets

The destination in our first demonstration.

It represents the client's existing CRM or lead spreadsheet.

We use an upsert operation matched by `event_key`, rather than blindly appending a new row on every attempt.

### Telegram

Our first operational alert channel.

It informs the operator about:

- Invalid events.
- Database errors.
- Destination failures.
- Recovery attempts.
- Successful recovery.

Telegram is an alerting channel, not the authoritative record of an event.

---

# PART 3 — SYSTEM ARCHITECTURE

## 3.1 Overall flow

```text
Lead Source
    |
    v
Authenticated Webhook
    |
    v
Validation & Normalisation
    |
    v
Supabase PostgreSQL
    |
    +---- Duplicate? ----> Return duplicate response
    |
    +---- Invalid? ------> Record rejection / alert
    |
    +---- Database error -> Return error
    |
    v
202 Accepted
    |
    v
Destination Delivery
    |
    +---- Success -------> Mark delivered
    |
    +---- Temporary error -> Retry queue
    |
    +---- Permanent error -> Needs attention
                              |
                              v
                         Telegram alert

Recovery Workflow
    |
    v
Find eligible failed/stuck events
    |
    v
Retry delivery safely
    |
    v
Update event status and history
```

**Architecture principle:** An event must be durably stored before we acknowledge acceptance. Destination delivery is a separate responsibility and must be recoverable.

The final workflow implementation must be tested to confirm that responding to the webhook does not accidentally terminate the downstream delivery path.

## 3.2 Our two core workflows

### Workflow A — Lead Intake and Delivery

Purpose: Accept incoming leads, validate them, prevent duplicates, store them and deliver them to the configured destination.

Responsibilities:

1. Authenticate incoming requests.
2. Validate required fields.
3. Normalise lead information.
4. Generate a stable event identity.
5. Insert the event into PostgreSQL atomically.
6. Return the correct HTTP response.
7. Deliver accepted events to the destination.
8. Update the event's delivery status.
9. Record destination failures.

### Workflow B — Recovery and Retry Engine

Purpose: Recover events that could not be delivered successfully.

Responsibilities:

1. Find eligible `retry_wait` events.
2. Identify stuck `processing` events.
3. Determine whether an event is eligible for another attempt.
4. Attempt delivery again.
5. Prevent duplicate destination records.
6. Update retry counters and status.
7. Escalate events that cannot be recovered automatically.
8. Notify the operator.

---

# PART 4 — DATABASE REFERENCE MANUAL

## 4.1 Database table

**Table:** `public.lead_events`

This is our central event ledger.

Every accepted lead event must have a durable record here.

## 4.2 Column-by-column explanation

| Column | Meaning | Purpose |
|---|---|---|
| `id` | Internal UUID | Identifies the database record. |
| `source_key` | Lead source identifier | Identifies where the event originated. |
| `source_event_id` | Original event identifier | Identifies the particular event at its source. |
| `event_key` | Generated unique identity | Used for consistent destination matching. |
| `status` | Current processing state | Shows what happened to the event. |
| `lead_name` | Customer name | Lead information. |
| `lead_phone` | Customer phone | Lead information. |
| `lead_email` | Customer email | Lead information. |
| `campaign` | Campaign identifier | Helps identify the marketing campaign. |
| `raw_payload` | Original incoming JSON | Preserves the received payload for investigation. |
| `retry_count` | Attempts made | Tracks retry activity. |
| `max_retries` | Retry limit | Prevents unlimited attempts. |
| `next_retry_at` | Next eligible attempt | Controls retry scheduling. |
| `processing_started_at` | Processing start time | Helps detect stuck events. |
| `delivered_at` | Successful delivery time | Records completion. |
| `last_error` | Most recent error | Helps investigate failures. |
| `created_at` | Creation time | Records when the event entered the ledger. |
| `updated_at` | Last modification time | Tracks changes to the record. |

## 4.3 Understanding event identity

Our database uses two important identifiers.

**Composite source identity:**

`source_key + source_event_id`

This prevents the same source event from being inserted more than once.

For example:

- Source: `meta_ads`
- Event ID: `evt-001`

Submitting that same combination again must not create another accepted event.

**Destination identity:**

`event_key`

Our generated key uses a length-prefixed source identifier:

`length(source_key) + ':' + source_key + ':' + source_event_id`

Example:

`8:meta_ads:evt-001`

The length prefix avoids ambiguity when identifiers contain separator characters.

The database enforces uniqueness for both identities.

## 4.4 Understanding the six statuses

| Status | Meaning | Next action |
|---|---|---|
| `queued` | Accepted and waiting for processing | Pick up for delivery. |
| `processing` | Delivery currently being attempted | Complete or recover if stuck. |
| `delivered` | Destination delivery confirmed | No normal retry. |
| `retry_wait` | Temporary delivery failure | Retry when eligible. |
| `needs_attention` | Automatic processing cannot continue | Human investigation required. |
| `rejected` | Invalid input rejected before acceptance | Correct the source data if appropriate. |

**Important:** A status is not merely a label. Every status transition must have a defined reason and a controlled workflow.

The actual implementation must also ensure that simultaneous workers cannot process the same event incorrectly.

## 4.5 Understanding database security

### Row Level Security (RLS)

RLS is a PostgreSQL mechanism for controlling which rows users can access.

We enable it on the event ledger.

### `anon` and `authenticated`

These are Supabase application roles.

Our current design revokes their direct table access.

### `service_role`

This is a privileged Supabase role used for trusted backend operations.

Our n8n PostgreSQL connection uses database credentials, not a public client key.

Never expose privileged credentials in browser code, GitHub or client-facing documentation.

### SSL

SSL encrypts the database connection.

Our local n8n installation uses the Supabase certificate configuration to verify the database server rather than simply disabling certificate verification.

---

# PART 5 — DEVELOPMENT JOURNEY AND BUILD CHECKLIST

This section records what we build and how we prove it works.

## Checkpoint 1 — Foundation

**Status: Completed according to the current project record.**

- [x] Create Supabase project.
- [x] Create `lead_events` table.
- [x] Add composite source uniqueness.
- [x] Add unique generated `event_key`.
- [x] Add six-state status constraint.
- [x] Add retry-related columns.
- [x] Add recovery index.
- [x] Add automatic `updated_at` trigger.
- [x] Enable RLS.
- [x] Restrict table access.
- [x] Grant database permissions to `service_role`.
- [x] Create `Client_CRM_Demo_Leads` Google Sheet.
- [x] Create the `Leads` tab and destination headers.
- [x] Connect n8n to Supabase through the Session Pooler.
- [x] Configure verified SSL.
- [x] Connect Google Sheets OAuth2.
- [x] Connect Telegram and verify the chat ID.

**Evidence to keep:**

- SQL schema file.
- Screenshot of the database table.
- Screenshot of n8n credential connection success.
- Screenshot of the Google Sheet headers.
- Successful Telegram test message.

## Checkpoint 2 — Workflow A

**Status: In progress / not yet verified.**

### A. Webhook and authentication

- [ ] Create `01_Lead_Intake_and_Delivery`.
- [ ] Add the POST Webhook.
- [ ] Configure Header Auth.
- [ ] Store a private webhook secret.
- [ ] Configure Respond to Webhook.
- [ ] Test that unauthenticated requests are blocked.

### B. Validation and normalisation

- [ ] Validate `source_key`.
- [ ] Validate `source_event_id`.
- [ ] Validate `lead_name`.
- [ ] Validate phone and email rules.
- [ ] Normalise phone numbers.
- [ ] Preserve the original payload.
- [ ] Reject invalid events.
- [ ] Test missing and malformed fields.

### C. Atomic event insertion

- [ ] Add PostgreSQL parameterised insert.
- [ ] Use `ON CONFLICT` for duplicate protection.
- [ ] Return a clear result for new events.
- [ ] Return a clear result for duplicate events.
- [ ] Handle database errors separately.
- [ ] Confirm that concurrent duplicate requests cannot create two records.

### D. HTTP responses

- [ ] Invalid event: HTTP 400.
- [ ] Newly accepted event: HTTP 202.
- [ ] Duplicate event: HTTP 200.
- [ ] Database failure: HTTP 500.

### E. Destination delivery

- [ ] Configure Google Sheets destination.
- [ ] Match rows using `event_key`.
- [ ] Use Append or Update Row.
- [ ] Update PostgreSQL after confirmed delivery.
- [ ] Record destination errors.
- [ ] Notify Telegram when delivery fails.

### Checkpoint 2 completion condition

A valid event must be durably accepted, delivered once to the demo destination and marked correctly in PostgreSQL.

A duplicate must not create another accepted event or another destination record.

## Checkpoint 3 — Workflow B

**Status: Pending.**

- [ ] Create `02_Lead_Recovery_Engine`.
- [ ] Add scheduled execution.
- [ ] Query eligible `retry_wait` records.
- [ ] Detect stale `processing` records.
- [ ] Define retry eligibility.
- [ ] Implement bounded retry logic.
- [ ] Implement backoff scheduling.
- [ ] Separate temporary and permanent failures.
- [ ] Prevent simultaneous recovery workers from claiming the same event.
- [ ] Replay using the original `event_key`.
- [ ] Update delivery status and retry count.
- [ ] Alert Telegram after failure and recovery.
- [ ] Escalate exhausted retries to `needs_attention`.

### Checkpoint 3 completion condition

A failed event must remain in the ledger and be recoverable without duplicating an already-delivered destination record.

## Checkpoint 4 — Reliability Testing

**Status: Pending.**

| Test | Action | Expected result |
|---|---|---|
| Normal delivery | Submit a valid event | One ledger record and one destination record. |
| Duplicate event | Submit the same event twice | One accepted event and no duplicate destination row. |
| Destination failure | Break destination access | Event remains recoverable and alert is generated. |
| Recovery | Restore access and replay | Event is delivered once and marked recovered/delivered according to the final status design. |
| Difficult failure | Destination write succeeds but ledger update fails | Replay updates the existing destination row without duplication. |

Additional tests before production:

- [ ] Concurrent duplicate requests.
- [ ] Invalid authentication.
- [ ] Invalid JSON or missing fields.
- [ ] Database unavailable.
- [ ] Destination rate limiting.
- [ ] Destination permission revoked.
- [ ] n8n restart during processing.
- [ ] Retry limit reached.
- [ ] Telegram notification failure.
- [ ] Recovery workflow runs twice.

**Do not mark a test passed because the workflow executed. Mark it passed only after checking the database, destination and execution logs.**

## Checkpoint 5 — Documentation and Demonstration

- [ ] Export Workflow A JSON.
- [ ] Export Workflow B JSON.
- [ ] Remove all credentials and secrets from exports.
- [ ] Save SQL schema.
- [ ] Prepare sample payloads.
- [ ] Prepare repeatable test commands.
- [ ] Write setup README.
- [ ] Record a three-minute demonstration.
- [ ] Document known limitations.
- [ ] Create a clean GitHub repository.

---

# PART 6 — CLIENT DEPLOYMENT PLAYBOOK

This is the most important section for turning the project into a repeatable service.

The demonstration environment is not the client's production environment.

Every client installation must have its own configuration, credentials, data destination and operational ownership.

## 6.1 Stage 1: Client discovery

Before installation, understand the client's actual lead pipeline.

Record:

| Information | Client-specific value |
|---|---|
| Business name | To be collected |
| Main contact | To be collected |
| Technical contact | To be collected |
| Lead source | Meta / Website / Google / Other |
| Source integration | To be identified |
| Destination CRM | To be identified |
| Destination account owner | To be identified |
| Approximate leads per day | To be measured |
| Peak lead volume | To be measured |
| Required fields | To be documented |
| Duplicate definition | To be agreed |
| Alert recipient | To be identified |
| Recovery contact | To be identified |
| Expected response time | To be agreed |

### Questions to ask the client

1. Where do your leads currently originate?
2. How do they reach your CRM?
3. Which destination should receive each lead?
4. What happens when that destination is unavailable?
5. How do you currently detect missing leads?
6. How should duplicates be identified?
7. Who should receive failure notifications?
8. Who is authorised to approve replay?
9. What data must be retained?
10. What is the expected daily lead volume?

**Never install a generic workflow before understanding the client's actual source and destination behaviour.**

## 6.2 Stage 2: Access and prerequisites

Collect only the permissions required for the agreed installation.

| Requirement | Why it is needed |
|---|---|
| n8n instance | Runs the automation workflows. |
| Supabase/database environment | Stores the event ledger. |
| PostgreSQL credentials | Allows n8n to read and update ledger records. |
| Source webhook access | Allows the source to send lead events. |
| Destination credentials | Allows delivery to the CRM or spreadsheet. |
| Alert channel | Sends operational notifications. |
| SSL configuration | Secures database communication. |

### Access rules

- Prefer client-owned accounts and projects.
- Use separate credentials for each client.
- Never reuse the demo database for production customer data.
- Never ask clients to send passwords through ordinary chat.
- Store secrets in the approved credential manager.
- Use least-privilege permissions wherever supported.
- Document who owns each account.
- Revoke access when the service relationship ends.

## 6.3 Stage 3: Client environment preparation

Before importing workflows:

- [ ] Confirm the client's n8n environment.
- [ ] Confirm database region and connectivity.
- [ ] Create the client's database table.
- [ ] Apply the approved schema.
- [ ] Configure database access and SSL.
- [ ] Create destination sheet/table or configure CRM.
- [ ] Create client-specific credentials.
- [ ] Create client-specific alert routing.
- [ ] Record the workflow version.
- [ ] Record the configuration values.

Do not assume that importing the n8n JSON automatically configures credentials or external accounts.

## 6.4 Stage 4: Source integration

For each source, document:

- Source name.
- Webhook URL.
- Authentication method.
- Event identifier availability.
- Payload format.
- Required fields.
- Retry behaviour of the source.
- Signature verification requirements.
- Expected event volume.

### Important integration rule

A source-provided event ID is preferable to an ID generated by our own workflow.

If the source does not provide a stable event ID, we must design and document a deterministic identity strategy. A phone number alone is not a safe universal duplicate identifier because the same person may submit multiple legitimate enquiries.

## 6.5 Stage 5: Destination integration

Document:

- Destination type.
- Destination account.
- Table, sheet or CRM object.
- Field mapping.
- Unique matching key.
- Authentication method.
- Rate limits.
- API error behaviour.
- Destination-specific update semantics.

### Field mapping template

| Incoming field | Destination field | Transformation |
|---|---|---|
| `lead_name` | To be mapped | Trim whitespace |
| `lead_phone` | To be mapped | Normalise |
| `lead_email` | To be mapped | Lowercase |
| `campaign` | To be mapped | Preserve value |
| `event_key` | To be mapped | Unique matching key |
| `delivered_at` | To be mapped | Delivery timestamp |

Every new destination requires a tested mapping. Do not assume all CRMs behave like Google Sheets.

## 6.6 Stage 6: Client-specific workflow configuration

Record:

- Client identifier.
- Source identifier.
- Webhook path.
- Authentication credential name.
- Database credential name.
- Destination credential name.
- Destination resource ID.
- Alert recipient.
- Retry policy.
- Maximum retry count.
- Recovery schedule.
- Retention policy.
- Workflow version.

Never put actual secret values in this handbook or GitHub.

## 6.7 Stage 7: Pre-production acceptance tests

Before activating production traffic:

- [ ] Valid lead accepted.
- [ ] Correct destination field mapping.
- [ ] Duplicate event blocked.
- [ ] Destination failure recorded.
- [ ] Alert delivered.
- [ ] Recovery successful.
- [ ] Difficult failure scenario tested.
- [ ] Invalid input rejected.
- [ ] Authentication verified.
- [ ] Logs reviewed.
- [ ] Client approves test results.

Record the date, test result, execution ID and responsible person.

## 6.8 Stage 8: Go-live

1. Obtain client approval.
2. Confirm production credentials.
3. Configure the production webhook.
4. Register the production webhook with the source.
5. Activate the production workflows.
6. Submit a controlled test lead.
7. Confirm ledger insertion.
8. Confirm destination delivery.
9. Confirm alert routing.
10. Monitor the first production events.
11. Record the activation date.

Do not switch over the client's entire lead flow until the controlled test succeeds.

## 6.9 Stage 9: Client handover

Give the client:

- A description of the system.
- A list of connected services.
- A clear explanation of what happens when delivery fails.
- The contact responsible for incidents.
- The agreed support arrangement.
- Known limitations.
- Account ownership information.
- The process for requesting changes.

The client must understand that this system monitors the events it receives. It cannot independently prove that an advertising platform generated every expected lead unless that source is separately reconciled.

---

# PART 7 — OPERATIONS AND TROUBLESHOOTING RUNBOOK

## 7.1 Normal daily operation

Monitor:

- Number of events accepted.
- Number delivered.
- Number awaiting retry.
- Number requiring attention.
- Oldest unresolved event.
- Failed destination requests.
- Stuck processing records.
- Failed alert notifications.

## 7.2 Common incidents

| Incident | Possible cause | Investigation |
|---|---|---|
| No leads arriving | Source webhook problem | Check source and webhook execution history. |
| Duplicate event blocked | Source retry or duplicate submission | Inspect source event ID and ledger. |
| Database insert fails | Credentials, network or database outage | Check Postgres connection and execution logs. |
| HTTP 429 | Destination rate limit | Respect retry guidance and backoff. |
| HTTP 5xx | Destination service failure | Retry within configured limits. |
| HTTP 401/403 | Expired or insufficient credentials | Verify permissions and credentials. |
| Event stuck processing | Execution interrupted | Check execution history and reclaim rules. |
| Telegram alert missing | Bot or chat configuration | Check Telegram credentials and delivery. |
| Duplicate destination row | Destination matching or idempotency failure | Inspect `event_key` mapping and upsert behaviour. |

## 7.3 Incident response procedure

For every production incident:

1. Identify the affected client.
2. Identify the affected event IDs.
3. Inspect the PostgreSQL ledger.
4. Inspect the corresponding n8n execution.
5. Identify the failure reason.
6. Determine whether the destination already received the lead.
7. Do not replay blindly.
8. Correct the underlying issue.
9. Replay only eligible events.
10. Verify the final destination record.
11. Record the incident and resolution.

**Critical rule:** Never retry a delivery merely because the previous execution timed out. First establish whether the destination accepted the original request. This is essential when an API does not provide idempotency guarantees.

## 7.4 Retry policy

The final retry policy must distinguish:

**Temporary errors**

Examples: HTTP 429, transient network errors, temporary HTTP 5xx responses.

Action: bounded retries with backoff.

**Permanent or configuration errors**

Examples: invalid destination mapping, revoked credentials, invalid payload.

Action: stop automatic retries when appropriate and move to `needs_attention`.

**Unknown outcome**

Example: destination write may have succeeded, but the response was lost.

Action: check destination state using the idempotency key before attempting another write.

Never use unlimited retries.

---

# PART 8 — SECURITY, DATA AND RELIABILITY

Before a client installation, verify:

- Client data is isolated.
- Credentials are not exposed.
- Database access is restricted.
- TLS certificate verification is enabled.
- Webhook authentication is configured.
- Source signatures are verified where supported.
- Sensitive data is not unnecessarily included in Telegram alerts.
- Database backups are configured and tested.
- Retention and deletion requirements are agreed.
- Logs do not unnecessarily expose personal information.
- n8n and connected services are maintained.

### Reliability limitations we must understand

1. PostgreSQL can guarantee uniqueness for our database event identity. It cannot guarantee that an external destination has processed a request exactly once.
2. Destination upsert behaviour depends on the destination's capabilities and matching semantics.
3. If a destination accepts a write but loses the response, we need reconciliation or an idempotency mechanism.
4. A database outage prevents durable acceptance. The sender must receive an error and retry according to its capabilities.
5. Our system cannot recover events that never reached the intake webhook unless we add source-side reconciliation.

These are engineering boundaries, not defects to hide from clients.

---

# PART 9 — MAINTENANCE AND MONTHLY SERVICE

The managed service must have a defined scope.

Potential maintenance responsibilities:

- Monitor workflow health.
- Investigate failed executions.
- Review unresolved events.
- Maintain destination credentials.
- Check retry queue health.
- Review stuck events.
- Maintain n8n and integration compatibility.
- Verify backups and recovery procedures.
- Report recurring failures.
- Implement agreed configuration changes.

### Monthly client report

| Metric | Value |
|---|---|
| Total accepted events | To be measured |
| Successfully delivered | To be measured |
| Duplicate events blocked | To be measured |
| Failed deliveries | To be measured |
| Events recovered | To be measured |
| Events requiring attention | To be measured |
| Oldest unresolved event | To be measured |
| Major incidents | To be documented |

Do not claim a lead was recovered or revenue was saved merely because a workflow retried successfully. Report what the system can actually verify.

---

# PART 10 — VERSION CONTROL AND REUSABLE PRODUCT MANAGEMENT

## 10.1 Repository structure

```text
lead-delivery-assurance/
│
├── README.md
├── PRODUCT_HANDBOOK.md
│
├── database/
│   └── lead-events.sql
│
├── workflows/
│   ├── 01_Lead_Intake_and_Delivery.json
│   └── 02_Lead_Recovery_Engine.json
│
├── tests/
│   ├── payloads/
│   ├── curl-tests/
│   └── acceptance-tests.md
│
├── documentation/
│   ├── architecture.md
│   ├── database-reference.md
│   ├── deployment-guide.md
│   ├── troubleshooting.md
│   ├── security-checklist.md
│   └── client-handover.md
│
└── changelog.md
```

## 10.2 Versioning rules

- Every tested workflow change receives a version entry.
- Never overwrite the only known-working production workflow without a rollback plan.
- Keep a clean demo environment.
- Keep each client's configuration separate.
- Export workflows without credentials.
- Never commit passwords, API tokens or private webhook secrets.
- Record database schema changes.
- Document breaking changes before deployment.

## 10.3 Change log template

| Date | Version | Change | Reason | Tested? |
|---|---|---|---|---|
| To be updated | 1.0 | Initial version | First working release | Pending |

---

# PART 11 — GLOSSARY

| Term | Simple explanation |
|---|---|
| API | A way for software systems to communicate. |
| Webhook | An HTTP request sent automatically when an event occurs. |
| Payload | The information contained in a request. |
| JSON | A structured format for exchanging data. |
| Validation | Checking whether incoming information meets requirements. |
| Normalisation | Converting data into a consistent format. |
| Event | A single occurrence, such as a new lead submission. |
| Event ledger | A durable record of events and their processing history. |
| Idempotency | Repeating an operation without creating an unintended duplicate effect. |
| Unique constraint | A database rule preventing duplicate values. |
| Atomic operation | An operation that succeeds or fails as one indivisible unit. |
| Upsert | Insert a record or update an existing matching record. |
| HTTP 202 | Request accepted for processing; not necessarily completed. |
| HTTP 400 | The request is invalid. |
| HTTP 401 | Authentication is missing or invalid. |
| HTTP 403 | Access is forbidden. |
| HTTP 429 | Too many requests; rate limit reached. |
| HTTP 500 | Server-side error. |
| HTTP 5xx | Server-side error category. |
| Retry | Attempting an operation again after failure. |
| Backoff | Waiting progressively longer before retrying. |
| Dead-letter queue | A place for events that cannot continue through normal processing. |
| Replay | Reattempting delivery of a previously stored event. |
| RLS | Row Level Security; database access control at row level. |
| SSL/TLS | Encryption and authentication for network connections. |
| OAuth2 | A delegated authorisation mechanism used to access services. |
| Credential | A secret or authorised connection used to access a service. |
| Rate limit | A restriction on how many requests can be made in a period. |
| Reconciliation | Comparing records across systems to identify missing or inconsistent results. |
| Recovery | Restoring normal operation and safely processing outstanding events. |
| Observability | The ability to understand system health from logs, metrics and alerts. |
| Rollback | Returning to a previously working version. |
| SLA | An agreed service-level commitment. |

---

# PART 12 — THE RULES WE FOLLOW

1. We build the smallest system that reliably solves the actual problem.
2. We do not add features merely to make the demo look impressive.
3. We understand every node, SQL statement, credential and configuration we deploy.
4. We test failure scenarios, not just successful executions.
5. We never claim exactly-once delivery across external systems without a mechanism that actually provides that guarantee.
6. We never replay blindly.
7. We keep customer data and credentials secure.
8. We document every important implementation change.
9. We do not mark a feature complete without evidence.
10. We do not promise a client a capability that has not been built and tested.

---

# PART 13 — CURRENT PROJECT STATUS

**Current environment:** Personal development/demo environment.

**Current stage:** Foundation completed; Workflow A is the next build milestone.

| Area | Current status |
|---|---|
| Supabase database | Completed according to project record |
| Event identity constraints | Configured |
| Database security | Configured |
| Google Sheets demo destination | Created |
| n8n PostgreSQL connection | Connected |
| Google Sheets OAuth2 | Connected |
| Telegram connection | Connected |
| Workflow A | Pending implementation and verification |
| Workflow B | Pending |
| Acceptance tests | Pending |
| Production deployment | Not yet validated |
| Paying client installation | Not yet validated |

## Immediate next action

Continue with:

**Workflow A — Authenticated Webhook → Validation → Atomic PostgreSQL Insert → Correct HTTP Response → Replay-Safe Destination Delivery.**

Do not start client deployment until the demo acceptance tests have passed.

---

# PART 14 — HOW TO USE THIS HANDBOOK

This is a living document, not a document to read once and forget.

Whenever we complete a meaningful step:

1. Record what was built.
2. Record why it was required.
3. Explain how it works.
4. Record the exact configuration.
5. Record the test performed.
6. Record the expected result.
7. Record the actual result.
8. Record any limitations or known issues.
9. Update the relevant checkpoint.
10. Update the client deployment instructions if the change affects installation.

### The documentation standard

For every important node, SQL statement, credential, integration or configuration, we must be able to answer:

- What is it?
- What does it do?
- Why are we using it?
- How does it work?
- What depends on it?
- How do we configure it?
- How do we test it?
- What can go wrong?
- How do we troubleshoot it?
- How do we reproduce it for a client?

**Our ultimate objective is not simply to build a working automation.**

It is to create a reliable, understandable, documented and repeatable service that we can confidently install, operate and maintain for paying clients without depending on guesswork or repeatedly starting from zero.