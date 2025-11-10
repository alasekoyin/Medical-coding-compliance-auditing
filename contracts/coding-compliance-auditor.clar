;; Medical Coding Compliance Auditor Contract
;; Audits medical codes, identifies documentation gaps, ensures compliance, prevents fraud, and optimizes reimbursement

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-input (err u105))
(define-constant err-compliance-violation (err u106))

;; Claim status constants
(define-constant status-pending u1)
(define-constant status-under-audit u2)
(define-constant status-approved u3)
(define-constant status-rejected u4)
(define-constant status-needs-documentation u5)

;; Alert severity levels
(define-constant severity-low u1)
(define-constant severity-medium u2)
(define-constant severity-high u3)
(define-constant severity-critical u4)

;; Data Variables
(define-data-var next-claim-id uint u1)
(define-data-var next-audit-id uint u1)
(define-data-var next-rule-id uint u1)
(define-data-var next-alert-id uint u1)
(define-data-var total-claims uint u0)
(define-data-var total-audits uint u0)

;; Data Maps
(define-map claims
  { claim-id: uint }
  {
    provider: principal,
    patient-ref: (string-ascii 50),
    diagnosis-codes: (string-ascii 200),
    procedure-codes: (string-ascii 200),
    billed-amount: uint,
    status: uint,
    submission-date: uint,
    payer: (string-ascii 100)
  }
)

(define-map audit-records
  { audit-id: uint }
  {
    claim-id: uint,
    auditor: principal,
    compliance-score: uint,
    findings: (string-ascii 500),
    recommendations: (string-ascii 500),
    audit-date: uint,
    reimbursement-impact: int,
    violations-found: uint
  }
)

(define-map documentation-requests
  { claim-id: uint }
  {
    requested-by: principal,
    request-reason: (string-ascii 300),
    requested-date: uint,
    fulfilled: bool,
    fulfillment-date: (optional uint)
  }
)

(define-map compliance-rules
  { rule-id: uint }
  {
    rule-name: (string-ascii 100),
    rule-description: (string-ascii 300),
    payer: (string-ascii 100),
    violation-penalty: uint,
    active: bool,
    created-date: uint
  }
)

(define-map provider-scores
  { provider: principal }
  {
    total-claims: uint,
    approved-claims: uint,
    rejected-claims: uint,
    compliance-score: uint,
    total-violations: uint,
    total-revenue: uint,
    last-updated: uint
  }
)

(define-map fraud-alerts
  { alert-id: uint }
  {
    claim-id: uint,
    provider: principal,
    alert-type: (string-ascii 100),
    severity: uint,
    description: (string-ascii 300),
    flagged-date: uint,
    investigated: bool,
    resolution: (optional (string-ascii 300))
  }
)

;; Public Functions

;; Submit a claim for audit
(define-public (submit-claim
    (patient-ref (string-ascii 50))
    (diagnosis-codes (string-ascii 200))
    (procedure-codes (string-ascii 200))
    (billed-amount uint)
    (payer (string-ascii 100)))
  (let
    (
      (claim-id (var-get next-claim-id))
    )
    (asserts! (> billed-amount u0) err-invalid-input)
    
    (map-set claims
      { claim-id: claim-id }
      {
        provider: tx-sender,
        patient-ref: patient-ref,
        diagnosis-codes: diagnosis-codes,
        procedure-codes: procedure-codes,
        billed-amount: billed-amount,
        status: status-pending,
        submission-date: block-height,
        payer: payer
      }
    )
    
    (var-set next-claim-id (+ claim-id u1))
    (var-set total-claims (+ (var-get total-claims) u1))
    (update-provider-stats tx-sender)
    (ok claim-id)
  )
)

;; Audit a claim
(define-public (audit-claim
    (claim-id uint)
    (compliance-score uint)
    (findings (string-ascii 500))
    (recommendations (string-ascii 500))
    (reimbursement-impact int)
    (violations-found uint))
  (let
    (
      (audit-id (var-get next-audit-id))
      (claim (unwrap! (map-get? claims { claim-id: claim-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= compliance-score u100) err-invalid-input)
    
    (map-set audit-records
      { audit-id: audit-id }
      {
        claim-id: claim-id,
        auditor: tx-sender,
        compliance-score: compliance-score,
        findings: findings,
        recommendations: recommendations,
        audit-date: block-height,
        reimbursement-impact: reimbursement-impact,
        violations-found: violations-found
      }
    )
    
    (map-set claims
      { claim-id: claim-id }
      (merge claim { status: status-under-audit })
    )
    
    (var-set next-audit-id (+ audit-id u1))
    (var-set total-audits (+ (var-get total-audits) u1))
    (ok audit-id)
  )
)

;; Approve a claim
(define-public (approve-claim (claim-id uint))
  (let
    (
      (claim (unwrap! (map-get? claims { claim-id: claim-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set claims
      { claim-id: claim-id }
      (merge claim { status: status-approved })
    )
    
    (let
      (
        (provider (get provider claim))
        (provider-data (get-or-create-provider-score provider))
      )
      (map-set provider-scores
        { provider: provider }
        (merge provider-data {
          approved-claims: (+ (get approved-claims provider-data) u1),
          total-revenue: (+ (get total-revenue provider-data) (get billed-amount claim))
        })
      )
    )
    (ok true)
  )
)

;; Reject a claim
(define-public (reject-claim (claim-id uint) (reason (string-ascii 300)))
  (let
    (
      (claim (unwrap! (map-get? claims { claim-id: claim-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set claims
      { claim-id: claim-id }
      (merge claim { status: status-rejected })
    )
    
    (let
      (
        (provider (get provider claim))
        (provider-data (get-or-create-provider-score provider))
      )
      (map-set provider-scores
        { provider: provider }
        (merge provider-data {
          rejected-claims: (+ (get rejected-claims provider-data) u1),
          total-violations: (+ (get total-violations provider-data) u1)
        })
      )
    )
    (ok true)
  )
)

;; Request additional documentation
(define-public (request-documentation
    (claim-id uint)
    (request-reason (string-ascii 300)))
  (let
    (
      (claim (unwrap! (map-get? claims { claim-id: claim-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set documentation-requests
      { claim-id: claim-id }
      {
        requested-by: tx-sender,
        request-reason: request-reason,
        requested-date: block-height,
        fulfilled: false,
        fulfillment-date: none
      }
    )
    
    (map-set claims
      { claim-id: claim-id }
      (merge claim { status: status-needs-documentation })
    )
    (ok true)
  )
)

;; Fulfill documentation request
(define-public (fulfill-documentation (claim-id uint))
  (let
    (
      (request (unwrap! (map-get? documentation-requests { claim-id: claim-id }) err-not-found))
      (claim (unwrap! (map-get? claims { claim-id: claim-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get provider claim)) err-unauthorized)
    
    (map-set documentation-requests
      { claim-id: claim-id }
      (merge request {
        fulfilled: true,
        fulfillment-date: (some block-height)
      })
    )
    
    (map-set claims
      { claim-id: claim-id }
      (merge claim { status: status-pending })
    )
    (ok true)
  )
)

;; Set compliance rule
(define-public (set-compliance-rule
    (rule-name (string-ascii 100))
    (rule-description (string-ascii 300))
    (payer (string-ascii 100))
    (violation-penalty uint))
  (let
    (
      (rule-id (var-get next-rule-id))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set compliance-rules
      { rule-id: rule-id }
      {
        rule-name: rule-name,
        rule-description: rule-description,
        payer: payer,
        violation-penalty: violation-penalty,
        active: true,
        created-date: block-height
      }
    )
    
    (var-set next-rule-id (+ rule-id u1))
    (ok rule-id)
  )
)

;; Flag fraud alert
(define-public (flag-fraud-alert
    (claim-id uint)
    (alert-type (string-ascii 100))
    (severity uint)
    (description (string-ascii 300)))
  (let
    (
      (alert-id (var-get next-alert-id))
      (claim (unwrap! (map-get? claims { claim-id: claim-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= severity severity-critical) err-invalid-input)
    
    (map-set fraud-alerts
      { alert-id: alert-id }
      {
        claim-id: claim-id,
        provider: (get provider claim),
        alert-type: alert-type,
        severity: severity,
        description: description,
        flagged-date: block-height,
        investigated: false,
        resolution: none
      }
    )
    
    (var-set next-alert-id (+ alert-id u1))
    (ok alert-id)
  )
)

;; Resolve fraud alert
(define-public (resolve-fraud-alert
    (alert-id uint)
    (resolution (string-ascii 300)))
  (let
    (
      (alert (unwrap! (map-get? fraud-alerts { alert-id: alert-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set fraud-alerts
      { alert-id: alert-id }
      (merge alert {
        investigated: true,
        resolution: (some resolution)
      })
    )
    (ok true)
  )
)

;; Read-Only Functions

;; Get claim details
(define-read-only (get-claim (claim-id uint))
  (map-get? claims { claim-id: claim-id })
)

;; Get audit record
(define-read-only (get-audit-record (audit-id uint))
  (map-get? audit-records { audit-id: audit-id })
)

;; Get documentation request
(define-read-only (get-documentation-request (claim-id uint))
  (map-get? documentation-requests { claim-id: claim-id })
)

;; Get compliance rule
(define-read-only (get-compliance-rule (rule-id uint))
  (map-get? compliance-rules { rule-id: rule-id })
)

;; Get provider score
(define-read-only (get-provider-score (provider principal))
  (map-get? provider-scores { provider: provider })
)

;; Get fraud alert
(define-read-only (get-fraud-alert (alert-id uint))
  (map-get? fraud-alerts { alert-id: alert-id })
)

;; Calculate reimbursement impact
(define-read-only (calculate-reimbursement-impact (claim-id uint))
  (match (map-get? claims { claim-id: claim-id })
    claim (ok (get billed-amount claim))
    err-not-found
  )
)

;; Get total claims
(define-read-only (get-total-claims)
  (ok (var-get total-claims))
)

;; Get total audits
(define-read-only (get-total-audits)
  (ok (var-get total-audits))
)

;; Check claim compliance status
(define-read-only (is-claim-compliant (claim-id uint))
  (match (map-get? claims { claim-id: claim-id })
    claim (ok (is-eq (get status claim) status-approved))
    err-not-found
  )
)

;; Private Functions

;; Update provider statistics
(define-private (update-provider-stats (provider principal))
  (let
    (
      (current-stats (get-or-create-provider-score provider))
    )
    (map-set provider-scores
      { provider: provider }
      (merge current-stats {
        total-claims: (+ (get total-claims current-stats) u1),
        last-updated: block-height
      })
    )
    true
  )
)

;; Get or create provider score
(define-private (get-or-create-provider-score (provider principal))
  (default-to
    {
      total-claims: u0,
      approved-claims: u0,
      rejected-claims: u0,
      compliance-score: u100,
      total-violations: u0,
      total-revenue: u0,
      last-updated: block-height
    }
    (map-get? provider-scores { provider: provider })
  )
)

