;; title: verification-access-contract
;; version: 1.0.0
;; summary: Smart contract that grants access for employers or third parties to verify authenticity
;; description: Manages verifier registration, access control, and verification audit trails

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u400))
(define-constant err-not-authorized (err u401))
(define-constant err-verifier-exists (err u402))
(define-constant err-verifier-not-found (err u403))
(define-constant err-certificate-not-found (err u404))
(define-constant err-access-denied (err u405))
(define-constant err-access-expired (err u406))
(define-constant err-invalid-duration (err u407))

;; Verifier type constants
(define-constant verifier-type-employer u1)
(define-constant verifier-type-institution u2)
(define-constant verifier-type-government u3)
(define-constant verifier-type-individual u4)

;; Data Variables
(define-data-var next-verifier-id uint u1)
(define-data-var next-verification-id uint u1)
(define-data-var next-access-grant-id uint u1)
(define-data-var total-verifiers uint u0)
(define-data-var total-verifications uint u0)
(define-data-var verification-fee uint u1000)

;; Data Maps
;; Verifier registry
(define-map verifiers
  { verifier-id: uint }
  {
    name: (string-ascii 100),
    verifier-type: uint,
    contact: principal,
    country: (string-ascii 50),
    organization-id: (string-ascii 50),
    active: bool,
    registration-date: uint,
    verifications-performed: uint
  }
)

;; Verifier lookup by principal
(define-map verifier-by-principal
  { contact: principal }
  { verifier-id: uint }
)

;; Verification records
(define-map verification-records
  { verification-id: uint }
  {
    certificate-id: uint,
    verifier-id: uint,
    verified-by: principal,
    verification-date: uint,
    verification-result: bool,
    notes: (string-ascii 200)
  }
)

;; Access grants
(define-map access-grants
  { grant-id: uint }
  {
    verifier-id: uint,
    certificate-id: uint,
    granted-by: principal,
    grant-date: uint,
    expiry-date: uint,
    active: bool
  }
)

;; Access grant lookup
(define-map verifier-access
  { verifier-id: uint, certificate-id: uint }
  { grant-id: uint, has-access: bool }
)

;; Certificate verification history
(define-map certificate-verifications
  { certificate-id: uint }
  { verification-ids: (list 50 uint), verification-count: uint }
)

;; Verifier statistics
(define-map verifier-stats
  { verifier-id: uint }
  {
    total-verifications: uint,
    successful-verifications: uint,
    last-verification-date: uint
  }
)

;; Verification reports
(define-map verification-reports
  { verification-id: uint }
  {
    report-hash: (buff 32),
    generated-date: uint,
    valid: bool
  }
)

;; Public Functions

;; Register verifier
(define-public (register-verifier
  (name (string-ascii 100))
  (verifier-type uint)
  (contact principal)
  (country (string-ascii 50))
  (organization-id (string-ascii 50))
)
  (let
    (
      (verifier-id (var-get next-verifier-id))
    )
    ;; Only owner can register verifiers
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    ;; Check verifier doesn't exist
    (asserts! (is-none (map-get? verifier-by-principal { contact: contact })) err-verifier-exists)
    ;; Validate verifier type
    (asserts! (and (>= verifier-type u1) (<= verifier-type u4)) err-not-authorized)
    
    ;; Store verifier
    (map-set verifiers
      { verifier-id: verifier-id }
      {
        name: name,
        verifier-type: verifier-type,
        contact: contact,
        country: country,
        organization-id: organization-id,
        active: true,
        registration-date: stacks-block-height,
        verifications-performed: u0
      }
    )
    
    ;; Map principal to verifier
    (map-set verifier-by-principal
      { contact: contact }
      { verifier-id: verifier-id }
    )
    
    ;; Initialize stats
    (map-set verifier-stats
      { verifier-id: verifier-id }
      {
        total-verifications: u0,
        successful-verifications: u0,
        last-verification-date: u0
      }
    )
    
    ;; Update counters
    (var-set next-verifier-id (+ verifier-id u1))
    (var-set total-verifiers (+ (var-get total-verifiers) u1))
    
    (ok verifier-id)
  )
)

;; Grant verification access
(define-public (grant-access
  (verifier-id uint)
  (certificate-id uint)
  (duration-blocks uint)
)
  (let
    (
      (grant-id (var-get next-access-grant-id))
    )
    ;; Only owner can grant access
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    ;; Validate verifier exists
    (asserts! (is-some (map-get? verifiers { verifier-id: verifier-id })) err-verifier-not-found)
    ;; Validate duration
    (asserts! (> duration-blocks u0) err-invalid-duration)
    
    ;; Create access grant
    (map-set access-grants
      { grant-id: grant-id }
      {
        verifier-id: verifier-id,
        certificate-id: certificate-id,
        granted-by: tx-sender,
        grant-date: stacks-block-height,
        expiry-date: (+ stacks-block-height duration-blocks),
        active: true
      }
    )
    
    ;; Map verifier-certificate to grant
    (map-set verifier-access
      { verifier-id: verifier-id, certificate-id: certificate-id }
      { grant-id: grant-id, has-access: true }
    )
    
    ;; Update counter
    (var-set next-access-grant-id (+ grant-id u1))
    
    (ok grant-id)
  )
)

;; Revoke access
(define-public (revoke-access (verifier-id uint) (certificate-id uint))
  (let
    (
      (access-data (unwrap! (map-get? verifier-access { verifier-id: verifier-id, certificate-id: certificate-id }) err-access-denied))
      (grant-id (get grant-id access-data))
      (grant (unwrap! (map-get? access-grants { grant-id: grant-id }) err-access-denied))
    )
    ;; Only owner can revoke
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    ;; Update grant
    (map-set access-grants
      { grant-id: grant-id }
      (merge grant { active: false })
    )
    
    ;; Update access mapping
    (map-set verifier-access
      { verifier-id: verifier-id, certificate-id: certificate-id }
      { grant-id: grant-id, has-access: false }
    )
    
    (ok true)
  )
)

;; Perform verification
(define-public (verify-certificate
  (certificate-id uint)
  (verification-result bool)
  (notes (string-ascii 200))
)
  (let
    (
      (verification-id (var-get next-verification-id))
      (verifier-data (map-get? verifier-by-principal { contact: tx-sender }))
    )
    ;; Validate caller is registered verifier
    (asserts! (is-some verifier-data) err-not-authorized)
    
    (let
      (
        (verifier-id (get verifier-id (unwrap! verifier-data err-verifier-not-found)))
        (verifier-info (unwrap! (map-get? verifiers { verifier-id: verifier-id }) err-verifier-not-found))
      )
      ;; Check verifier is active
      (asserts! (get active verifier-info) err-not-authorized)
      ;; Check access
      (asserts! (unwrap! (has-valid-access verifier-id certificate-id) err-access-denied) err-access-denied)
      
      ;; Store verification record
      (map-set verification-records
        { verification-id: verification-id }
        {
          certificate-id: certificate-id,
          verifier-id: verifier-id,
          verified-by: tx-sender,
          verification-date: stacks-block-height,
          verification-result: verification-result,
          notes: notes
        }
      )
      
      ;; Update certificate verification history
      (match (map-get? certificate-verifications { certificate-id: certificate-id })
        existing-verifications
          (map-set certificate-verifications
            { certificate-id: certificate-id }
            {
              verification-ids: (unwrap! (as-max-len? (append (get verification-ids existing-verifications) verification-id) u50) err-certificate-not-found),
              verification-count: (+ (get verification-count existing-verifications) u1)
            }
          )
        (map-set certificate-verifications
          { certificate-id: certificate-id }
          { verification-ids: (list verification-id), verification-count: u1 }
        )
      )
      
      ;; Update verifier stats
      (match (map-get? verifier-stats { verifier-id: verifier-id })
        stats
          (map-set verifier-stats
            { verifier-id: verifier-id }
            {
              total-verifications: (+ (get total-verifications stats) u1),
              successful-verifications: (if verification-result (+ (get successful-verifications stats) u1) (get successful-verifications stats)),
              last-verification-date: stacks-block-height
            }
          )
        true
      )
      
      ;; Update verifier performed count
      (map-set verifiers
        { verifier-id: verifier-id }
        (merge verifier-info { verifications-performed: (+ (get verifications-performed verifier-info) u1) })
      )
      
      ;; Update counters
      (var-set next-verification-id (+ verification-id u1))
      (var-set total-verifications (+ (var-get total-verifications) u1))
      
      (ok verification-id)
    )
  )
)

;; Issue verification report
(define-public (issue-report (verification-id uint) (report-hash (buff 32)))
  (let
    (
      (verification (unwrap! (map-get? verification-records { verification-id: verification-id }) err-certificate-not-found))
      (verifier-data (map-get? verifier-by-principal { contact: tx-sender }))
    )
    ;; Check caller is the verifier who performed verification
    (asserts! 
      (or
        (is-eq tx-sender (get verified-by verification))
        (is-eq tx-sender contract-owner)
      )
      err-not-authorized
    )
    
    ;; Store report
    (map-set verification-reports
      { verification-id: verification-id }
      {
        report-hash: report-hash,
        generated-date: stacks-block-height,
        valid: true
      }
    )
    
    (ok true)
  )
)

;; Update verifier status
(define-public (update-verifier-status (verifier-id uint) (active bool))
  (let
    (
      (verifier (unwrap! (map-get? verifiers { verifier-id: verifier-id }) err-verifier-not-found))
    )
    ;; Only owner can update
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    ;; Update status
    (map-set verifiers
      { verifier-id: verifier-id }
      (merge verifier { active: active })
    )
    
    (ok true)
  )
)

;; Read Only Functions

;; Get verifier details
(define-read-only (get-verifier (verifier-id uint))
  (map-get? verifiers { verifier-id: verifier-id })
)

;; Get verifier by principal
(define-read-only (get-verifier-by-principal (contact principal))
  (match (map-get? verifier-by-principal { contact: contact })
    verifier-data (map-get? verifiers { verifier-id: (get verifier-id verifier-data) })
    none
  )
)

;; Get verification record
(define-read-only (get-verification-record (verification-id uint))
  (map-get? verification-records { verification-id: verification-id })
)

;; Get access grant
(define-read-only (get-access-grant (grant-id uint))
  (map-get? access-grants { grant-id: grant-id })
)

;; Check if verifier has valid access
(define-read-only (has-valid-access (verifier-id uint) (certificate-id uint))
  (match (map-get? verifier-access { verifier-id: verifier-id, certificate-id: certificate-id })
    access-data
      (if (get has-access access-data)
        (match (map-get? access-grants { grant-id: (get grant-id access-data) })
          grant
            (ok (and 
              (get active grant)
              (< stacks-block-height (get expiry-date grant))
            ))
          (ok false)
        )
        (ok false)
      )
    (ok false)
  )
)

;; Get certificate verification history
(define-read-only (get-certificate-verification-history (certificate-id uint))
  (map-get? certificate-verifications { certificate-id: certificate-id })
)

;; Get verifier statistics
(define-read-only (get-verifier-stats (verifier-id uint))
  (map-get? verifier-stats { verifier-id: verifier-id })
)

;; Get verification report
(define-read-only (get-verification-report (verification-id uint))
  (map-get? verification-reports { verification-id: verification-id })
)

;; Get total verifiers
(define-read-only (get-total-verifiers)
  (ok (var-get total-verifiers))
)

;; Get total verifications
(define-read-only (get-total-verifications)
  (ok (var-get total-verifications))
)

;; Get verification fee
(define-read-only (get-verification-fee)
  (ok (var-get verification-fee))
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)
