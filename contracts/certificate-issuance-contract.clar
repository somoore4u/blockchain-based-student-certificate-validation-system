;; title: certificate-issuance-contract
;; version: 1.0.0
;; summary: Smart contract to issue digitally signed certificates stored immutably on the blockchain
;; description: Manages certificate lifecycle including issuance, revocation, and metadata storage

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-authorized (err u301))
(define-constant err-institution-exists (err u302))
(define-constant err-institution-not-found (err u303))
(define-constant err-certificate-exists (err u304))
(define-constant err-certificate-not-found (err u305))
(define-constant err-invalid-data (err u306))
(define-constant err-certificate-revoked (err u307))
(define-constant err-batch-limit-exceeded (err u308))

;; Certificate status constants
(define-constant status-active u1)
(define-constant status-revoked u2)
(define-constant status-suspended u3)

;; Data Variables
(define-data-var next-institution-id uint u1)
(define-data-var next-certificate-id uint u1)
(define-data-var total-institutions uint u0)
(define-data-var total-certificates uint u0)
(define-data-var total-active-certificates uint u0)

;; Data Maps
;; Institution registry
(define-map institutions
  { institution-id: uint }
  {
    name: (string-ascii 100),
    admin: principal,
    country: (string-ascii 50),
    active: bool,
    registration-block: uint,
    certificates-issued: uint,
    accreditation-id: (string-ascii 50)
  }
)

;; Institution lookup by principal
(define-map institution-by-principal
  { admin: principal }
  { institution-id: uint }
)

;; Certificate records
(define-map certificates
  { certificate-id: uint }
  {
    student-name: (string-ascii 100),
    student-id: (string-ascii 50),
    institution-id: uint,
    degree-type: (string-ascii 100),
    major: (string-ascii 100),
    graduation-date: uint,
    issue-date: uint,
    gpa: uint,
    honors: (string-ascii 50),
    certificate-hash: (buff 32),
    status: uint,
    issued-by: principal
  }
)

;; Student certificates mapping
(define-map student-certificates
  { student-id: (string-ascii 50), institution-id: uint }
  { certificate-ids: (list 20 uint) }
)

;; Certificate lookup by hash
(define-map certificate-by-hash
  { certificate-hash: (buff 32) }
  { certificate-id: uint }
)

;; Institution authorization
(define-map authorized-institutions
  { institution-id: uint }
  { authorized: bool, authorization-date: uint }
)

;; Batch issuance tracking
(define-map batch-issuance
  { batch-id: uint }
  {
    institution-id: uint,
    certificate-count: uint,
    batch-date: uint,
    certificate-ids: (list 100 uint)
  }
)

(define-data-var next-batch-id uint u1)

;; Public Functions

;; Register new institution
(define-public (register-institution 
  (name (string-ascii 100))
  (admin principal)
  (country (string-ascii 50))
  (accreditation-id (string-ascii 50))
)
  (let
    (
      (institution-id (var-get next-institution-id))
    )
    ;; Only owner can register institutions
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    ;; Check institution doesn't exist
    (asserts! (is-none (map-get? institution-by-principal { admin: admin })) err-institution-exists)
    
    ;; Store institution
    (map-set institutions
      { institution-id: institution-id }
      {
        name: name,
        admin: admin,
        country: country,
        active: true,
        registration-block: stacks-block-height,
        certificates-issued: u0,
        accreditation-id: accreditation-id
      }
    )
    
    ;; Map principal to institution
    (map-set institution-by-principal
      { admin: admin }
      { institution-id: institution-id }
    )
    
    ;; Authorize institution
    (map-set authorized-institutions
      { institution-id: institution-id }
      { authorized: true, authorization-date: stacks-block-height }
    )
    
    ;; Update counters
    (var-set next-institution-id (+ institution-id u1))
    (var-set total-institutions (+ (var-get total-institutions) u1))
    
    (ok institution-id)
  )
)

;; Issue certificate
(define-public (issue-certificate
  (student-name (string-ascii 100))
  (student-id (string-ascii 50))
  (degree-type (string-ascii 100))
  (major (string-ascii 100))
  (graduation-date uint)
  (gpa uint)
  (honors (string-ascii 50))
  (certificate-hash (buff 32))
)
  (let
    (
      (certificate-id (var-get next-certificate-id))
      (institution-data (map-get? institution-by-principal { admin: tx-sender }))
    )
    ;; Validate caller is registered institution
    (asserts! (is-some institution-data) err-not-authorized)
    
    (let
      (
        (institution-id (get institution-id (unwrap! institution-data err-not-authorized)))
        (institution-info (unwrap! (map-get? institutions { institution-id: institution-id }) err-institution-not-found))
      )
      ;; Check institution is active
      (asserts! (get active institution-info) err-not-authorized)
      ;; Check certificate hash doesn't exist
      (asserts! (is-none (map-get? certificate-by-hash { certificate-hash: certificate-hash })) err-certificate-exists)
      ;; Validate GPA (0-400 for 0.00-4.00)
      (asserts! (<= gpa u400) err-invalid-data)
      
      ;; Store certificate
      (map-set certificates
        { certificate-id: certificate-id }
        {
          student-name: student-name,
          student-id: student-id,
          institution-id: institution-id,
          degree-type: degree-type,
          major: major,
          graduation-date: graduation-date,
          issue-date: stacks-block-height,
          gpa: gpa,
          honors: honors,
          certificate-hash: certificate-hash,
          status: status-active,
          issued-by: tx-sender
        }
      )
      
      ;; Map hash to certificate ID
      (map-set certificate-by-hash
        { certificate-hash: certificate-hash }
        { certificate-id: certificate-id }
      )
      
      ;; Update student certificates
      (match (map-get? student-certificates { student-id: student-id, institution-id: institution-id })
        existing-certs
          (map-set student-certificates
            { student-id: student-id, institution-id: institution-id }
            { certificate-ids: (unwrap! (as-max-len? (append (get certificate-ids existing-certs) certificate-id) u20) err-batch-limit-exceeded) }
          )
        (map-set student-certificates
          { student-id: student-id, institution-id: institution-id }
          { certificate-ids: (list certificate-id) }
        )
      )
      
      ;; Update institution stats
      (map-set institutions
        { institution-id: institution-id }
        (merge institution-info { certificates-issued: (+ (get certificates-issued institution-info) u1) })
      )
      
      ;; Update counters
      (var-set next-certificate-id (+ certificate-id u1))
      (var-set total-certificates (+ (var-get total-certificates) u1))
      (var-set total-active-certificates (+ (var-get total-active-certificates) u1))
      
      (ok certificate-id)
    )
  )
)

;; Revoke certificate
(define-public (revoke-certificate (certificate-id uint) (reason (string-ascii 200)))
  (let
    (
      (certificate (unwrap! (map-get? certificates { certificate-id: certificate-id }) err-certificate-not-found))
      (institution-data (map-get? institution-by-principal { admin: tx-sender }))
    )
    ;; Validate caller
    (asserts! (is-some institution-data) err-not-authorized)
    
    (let
      (
        (institution-id (get institution-id (unwrap! institution-data err-not-authorized)))
      )
      ;; Check certificate belongs to institution
      (asserts! (is-eq (get institution-id certificate) institution-id) err-not-authorized)
      ;; Check certificate is not already revoked
      (asserts! (is-eq (get status certificate) status-active) err-certificate-revoked)
      
      ;; Update certificate status
      (map-set certificates
        { certificate-id: certificate-id }
        (merge certificate { status: status-revoked })
      )
      
      ;; Update active certificate count
      (var-set total-active-certificates (- (var-get total-active-certificates) u1))
      
      (ok true)
    )
  )
)

;; Update institution status
(define-public (update-institution-status (institution-id uint) (active bool))
  (let
    (
      (institution (unwrap! (map-get? institutions { institution-id: institution-id }) err-institution-not-found))
    )
    ;; Only owner can update
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    ;; Update institution
    (map-set institutions
      { institution-id: institution-id }
      (merge institution { active: active })
    )
    
    (ok true)
  )
)

;; Read Only Functions

;; Get institution details
(define-read-only (get-institution (institution-id uint))
  (map-get? institutions { institution-id: institution-id })
)

;; Get institution by principal
(define-read-only (get-institution-by-principal (admin principal))
  (match (map-get? institution-by-principal { admin: admin })
    inst-data (map-get? institutions { institution-id: (get institution-id inst-data) })
    none
  )
)

;; Get certificate details
(define-read-only (get-certificate (certificate-id uint))
  (map-get? certificates { certificate-id: certificate-id })
)

;; Get certificate by hash
(define-read-only (get-certificate-by-hash (certificate-hash (buff 32)))
  (match (map-get? certificate-by-hash { certificate-hash: certificate-hash })
    cert-data (map-get? certificates { certificate-id: (get certificate-id cert-data) })
    none
  )
)

;; Get student certificates
(define-read-only (get-student-certificates (student-id (string-ascii 50)) (institution-id uint))
  (map-get? student-certificates { student-id: student-id, institution-id: institution-id })
)

;; Check certificate validity
(define-read-only (is-certificate-valid (certificate-id uint))
  (match (map-get? certificates { certificate-id: certificate-id })
    cert-data (ok (is-eq (get status cert-data) status-active))
    err-certificate-not-found
  )
)

;; Verify certificate hash
(define-read-only (verify-certificate-hash (certificate-id uint) (hash (buff 32)))
  (match (map-get? certificates { certificate-id: certificate-id })
    cert-data (ok (is-eq (get certificate-hash cert-data) hash))
    err-certificate-not-found
  )
)

;; Get total certificates
(define-read-only (get-total-certificates)
  (ok (var-get total-certificates))
)

;; Get total active certificates
(define-read-only (get-total-active-certificates)
  (ok (var-get total-active-certificates))
)

;; Get total institutions
(define-read-only (get-total-institutions)
  (ok (var-get total-institutions))
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; Check institution authorization
(define-read-only (is-institution-authorized (institution-id uint))
  (match (map-get? authorized-institutions { institution-id: institution-id })
    auth-data (ok (get authorized auth-data))
    (ok false)
  )
)
