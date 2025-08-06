;; Continuing Education Requirement Tracking Contract
;; Monitors mandatory training requirements for licensed professionals

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-INPUT (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-ALREADY-EXISTS (err u103))
(define-constant ERR-INVALID-STATUS (err u104))

;; Data Variables
(define-data-var next-requirement-id uint u1)
(define-data-var next-course-id uint u1)
(define-data-var next-completion-id uint u1)

;; Education Status
(define-constant STATUS-COMPLIANT u1)
(define-constant STATUS-NON-COMPLIANT u2)
(define-constant STATUS-GRACE-PERIOD u3)

;; Course Status
(define-constant COURSE-ACTIVE u1)
(define-constant COURSE-INACTIVE u2)
(define-constant COURSE-SUSPENDED u3)

;; Data Maps
(define-map education-requirements
  { professional: principal, license-type: uint }
  {
    required-credits: uint,
    current-credits: uint,
    compliance-period: uint, ;; in blocks
    last-compliance-check: uint,
    status: uint,
    deadline: uint
  }
)

(define-map approved-courses
  { course-id: uint }
  {
    provider: principal,
    course-name: (string-ascii 100),
    course-description: (string-ascii 500),
    credit-hours: uint,
    license-types: (list 10 uint),
    status: uint,
    approved-at: uint,
    expires-at: uint
  }
)

(define-map course-completions
  { completion-id: uint }
  {
    professional: principal,
    course-id: uint,
    completion-date: uint,
    credits-earned: uint,
    certificate-hash: (buff 32),
    verified: bool,
    verifier: (optional principal)
  }
)

(define-map professional-completions
  { professional: principal }
  { completion-ids: (list 100 uint) }
)

(define-map authorized-providers
  { provider: principal }
  { authorized: bool, approved-at: uint }
)

(define-map authorized-verifiers
  { verifier: principal }
  { authorized: bool }
)

;; Authorization Functions
(define-public (add-education-provider (provider principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (ok (map-set authorized-providers
      { provider: provider }
      { authorized: true, approved-at: block-height }))
  )
)

(define-public (add-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (ok (map-set authorized-verifiers { verifier: verifier } { authorized: true }))
  )
)

;; Education Requirement Functions
(define-public (set-education-requirement
  (professional principal)
  (license-type uint)
  (required-credits uint)
  (compliance-period uint)
  (deadline uint)
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> required-credits u0) ERR-INVALID-INPUT)
    (asserts! (> compliance-period u0) ERR-INVALID-INPUT)
    (asserts! (> deadline block-height) ERR-INVALID-INPUT)

    (map-set education-requirements
      { professional: professional, license-type: license-type }
      {
        required-credits: required-credits,
        current-credits: u0,
        compliance-period: compliance-period,
        last-compliance-check: block-height,
        status: STATUS-NON-COMPLIANT,
        deadline: deadline
      }
    )

    (ok true)
  )
)

;; Course Management Functions
(define-public (submit-course-for-approval
  (course-name (string-ascii 100))
  (course-description (string-ascii 500))
  (credit-hours uint)
  (license-types (list 10 uint))
  (expires-at uint)
)
  (let
    (
      (course-id (var-get next-course-id))
      (provider-auth (default-to { authorized: false, approved-at: u0 }
        (map-get? authorized-providers { provider: tx-sender })))
    )
    (asserts! (get authorized provider-auth) ERR-NOT-AUTHORIZED)
    (asserts! (> (len course-name) u0) ERR-INVALID-INPUT)
    (asserts! (> credit-hours u0) ERR-INVALID-INPUT)
    (asserts! (> expires-at block-height) ERR-INVALID-INPUT)

    (map-set approved-courses
      { course-id: course-id }
      {
        provider: tx-sender,
        course-name: course-name,
        course-description: course-description,
        credit-hours: credit-hours,
        license-types: license-types,
        status: COURSE-ACTIVE,
        approved-at: block-height,
        expires-at: expires-at
      }
    )

    (var-set next-course-id (+ course-id u1))
    (ok course-id)
  )
)

(define-public (record-course-completion
  (professional principal)
  (course-id uint)
  (completion-date uint)
  (certificate-hash (buff 32))
)
  (let
    (
      (completion-id (var-get next-completion-id))
      (course (unwrap! (map-get? approved-courses { course-id: course-id }) ERR-NOT-FOUND))
      (current-completions (default-to { completion-ids: (list) }
        (map-get? professional-completions { professional: professional })))
    )
    (asserts! (is-eq tx-sender (get provider course)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status course) COURSE-ACTIVE) ERR-INVALID-STATUS)
    (asserts! (<= completion-date block-height) ERR-INVALID-INPUT)

    ;; Record completion
    (map-set course-completions
      { completion-id: completion-id }
      {
        professional: professional,
        course-id: course-id,
        completion-date: completion-date,
        credits-earned: (get credit-hours course),
        certificate-hash: certificate-hash,
        verified: false,
        verifier: none
      }
    )

    ;; Update professional's completion list
    (map-set professional-completions
      { professional: professional }
      { completion-ids: (unwrap! (as-max-len?
        (append (get completion-ids current-completions) completion-id) u100) ERR-INVALID-INPUT) }
    )

    (var-set next-completion-id (+ completion-id u1))
    (ok completion-id)
  )
)

(define-public (verify-completion (completion-id uint))
  (let
    (
      (completion (unwrap! (map-get? course-completions { completion-id: completion-id }) ERR-NOT-FOUND))
      (verifier-auth (default-to { authorized: false }
        (map-get? authorized-verifiers { verifier: tx-sender })))
    )
    (asserts! (get authorized verifier-auth) ERR-NOT-AUTHORIZED)
    (asserts! (not (get verified completion)) ERR-INVALID-STATUS)

    (map-set course-completions
      { completion-id: completion-id }
      (merge completion {
        verified: true,
        verifier: (some tx-sender)
      })
    )

    (ok true)
  )
)

(define-public (update-compliance-status (professional principal) (license-type uint))
  (let
    (
      (requirement (unwrap! (map-get? education-requirements
        { professional: professional, license-type: license-type }) ERR-NOT-FOUND))
      (completions (default-to { completion-ids: (list) }
        (map-get? professional-completions { professional: professional })))
      (total-credits (fold calculate-verified-credits (get completion-ids completions) u0))
      (new-status (if (>= total-credits (get required-credits requirement))
                    STATUS-COMPLIANT
                    (if (< block-height (get deadline requirement))
                      STATUS-NON-COMPLIANT
                      STATUS-GRACE-PERIOD)))
    )
    (map-set education-requirements
      { professional: professional, license-type: license-type }
      (merge requirement {
        current-credits: total-credits,
        last-compliance-check: block-height,
        status: new-status
      })
    )

    (ok new-status)
  )
)

;; Helper Functions
(define-private (calculate-verified-credits (completion-id uint) (total uint))
  (let
    (
      (completion (map-get? course-completions { completion-id: completion-id }))
    )
    (match completion
      comp (if (get verified comp)
             (+ total (get credits-earned comp))
             total)
      total
    )
  )
)

;; Read-only Functions
(define-read-only (get-education-requirement (professional principal) (license-type uint))
  (map-get? education-requirements { professional: professional, license-type: license-type })
)

(define-read-only (get-course (course-id uint))
  (map-get? approved-courses { course-id: course-id })
)

(define-read-only (get-completion (completion-id uint))
  (map-get? course-completions { completion-id: completion-id })
)

(define-read-only (get-professional-completions (professional principal))
  (map-get? professional-completions { professional: professional })
)

(define-read-only (is-authorized-provider (provider principal))
  (default-to false (get authorized (map-get? authorized-providers { provider: provider })))
)

(define-read-only (is-authorized-verifier (verifier principal))
  (default-to false (get authorized (map-get? authorized-verifiers { verifier: verifier })))
)
