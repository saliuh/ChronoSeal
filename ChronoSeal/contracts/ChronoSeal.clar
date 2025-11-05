;; ChronoSeal - Decentralized Timestamp Proof Archive on Stacks
;; A smart contract for immutable temporal evidence and prior art protection

;; Constants
(define-constant ARCHIVE_CONTROLLER tx-sender)
(define-constant ERR_ACCESS_DENIED (err u300))
(define-constant ERR_PROOF_EXISTS (err u301))
(define-constant ERR_PROOF_ABSENT (err u302))
(define-constant ERR_DIGEST_INVALID (err u303))
(define-constant ERR_CHARGE_INVALID (err u304))
(define-constant ERR_TRANSACTION_FAILED (err u305))

;; Data Variables
(define-data-var archival-charge uint u1500000) ;; 1.5 STX in microSTX
(define-data-var proofs-archived uint u0)
(define-data-var archive-operational bool true)

;; Data Maps
(define-map temporal-proofs 
  { proof-digest: (buff 32) }
  {
    creator: principal,
    sealed-at: uint,
    block-number: uint,
    annotation: (string-ascii 256),
    charge-amount: uint
  }
)

(define-map creator-proof-registry
  { creator: principal }
  { quantity: uint }
)

(define-map proof-authorship
  { proof-digest: (buff 32) }
  { author: principal }
)

;; Public Functions

;; Archive a timestamp proof
(define-public (archive-proof (proof-digest (buff 32)) (annotation (string-ascii 256)))
  (let
    (
      (required-charge (var-get archival-charge))
      (current-block block-height)
      (sealed-time (unwrap! (get-block-info? time current-block) ERR_DIGEST_INVALID))
    )
    (asserts! (var-get archive-operational) ERR_ACCESS_DENIED)
    (asserts! (> (len proof-digest) u0) ERR_DIGEST_INVALID)
    (asserts! (is-none (map-get? temporal-proofs { proof-digest: proof-digest })) ERR_PROOF_EXISTS)
    
    ;; Transfer archival fee
    (try! (stx-transfer? required-charge tx-sender (as-contract tx-sender)))
    
    ;; Store temporal proof
    (map-set temporal-proofs
      { proof-digest: proof-digest }
      {
        creator: tx-sender,
        sealed-at: sealed-time,
        block-number: current-block,
        annotation: annotation,
        charge-amount: required-charge
      }
    )
    
    ;; Record authorship
    (map-set proof-authorship
      { proof-digest: proof-digest }
      { author: tx-sender }
    )
    
    ;; Update creator registry
    (map-set creator-proof-registry
      { creator: tx-sender }
      { quantity: (+ (fetch-creator-quantity tx-sender) u1) }
    )
    
    ;; Increment archive counter
    (var-set proofs-archived (+ (var-get proofs-archived) u1))
    
    (ok { 
      proof-digest: proof-digest,
      creator: tx-sender,
      sealed-at: sealed-time,
      block-number: current-block
    })
  )
)

;; Validate a timestamp proof
(define-public (validate-proof (proof-digest (buff 32)))
  (match (map-get? temporal-proofs { proof-digest: proof-digest })
    proof-data (ok proof-data)
    ERR_PROOF_ABSENT
  )
)

;; Update proof annotation
(define-public (update-annotation (proof-digest (buff 32)) (revised-annotation (string-ascii 256)))
  (let
    (
      (stored-proof (unwrap! (map-get? temporal-proofs { proof-digest: proof-digest }) ERR_PROOF_ABSENT))
      (authorship-data (unwrap! (map-get? proof-authorship { proof-digest: proof-digest }) ERR_PROOF_ABSENT))
    )
    (asserts! (is-eq tx-sender (get author authorship-data)) ERR_ACCESS_DENIED)
    
    (map-set temporal-proofs
      { proof-digest: proof-digest }
      (merge stored-proof { annotation: revised-annotation })
    )
    
    (ok true)
  )
)

;; Mass archive proofs
(define-public (mass-archive (proof-digests (list 10 (buff 32))) (annotations (list 10 (string-ascii 256))))
  (let
    (
      (total-charge (* (var-get archival-charge) (len proof-digests)))
    )
    (asserts! (var-get archive-operational) ERR_ACCESS_DENIED)
    (asserts! (is-eq (len proof-digests) (len annotations)) ERR_DIGEST_INVALID)
    
    ;; Transfer cumulative charge
    (try! (stx-transfer? total-charge tx-sender (as-contract tx-sender)))
    
    ;; Archive all proofs
    (ok (map execute-proof-archival proof-digests annotations))
  )
)

;; Admin Functions

;; Modify archival charge
(define-public (modify-archival-charge (updated-charge uint))
  (begin
    (asserts! (is-eq tx-sender ARCHIVE_CONTROLLER) ERR_ACCESS_DENIED)
    (asserts! (> updated-charge u0) ERR_CHARGE_INVALID)
    (var-set archival-charge updated-charge)
    (ok updated-charge)
  )
)

;; Switch archive status
(define-public (switch-archive (operational bool))
  (begin
    (asserts! (is-eq tx-sender ARCHIVE_CONTROLLER) ERR_ACCESS_DENIED)
    (var-set archive-operational operational)
    (ok operational)
  )
)

;; Retrieve accumulated charges
(define-public (retrieve-charges (sum uint) (beneficiary principal))
  (begin
    (asserts! (is-eq tx-sender ARCHIVE_CONTROLLER) ERR_ACCESS_DENIED)
    (try! (as-contract (stx-transfer? sum tx-sender beneficiary)))
    (ok sum)
  )
)

;; Read-only Functions

;; Fetch proof specifics
(define-read-only (fetch-proof-specifics (proof-digest (buff 32)))
  (map-get? temporal-proofs { proof-digest: proof-digest })
)

;; Fetch proof author
(define-read-only (fetch-proof-author (proof-digest (buff 32)))
  (map-get? proof-authorship { proof-digest: proof-digest })
)

;; Check proof registration
(define-read-only (is-proof-registered (proof-digest (buff 32)))
  (is-some (map-get? temporal-proofs { proof-digest: proof-digest }))
)

;; Fetch creator's quantity
(define-read-only (fetch-creator-quantity (creator principal))
  (default-to u0 (get quantity (map-get? creator-proof-registry { creator: creator })))
)

;; Fetch archival charge
(define-read-only (fetch-archival-charge)
  (var-get archival-charge)
)

;; Fetch total proofs
(define-read-only (fetch-proofs-archived)
  (var-get proofs-archived)
)

;; Check operational status
(define-read-only (is-archive-operational)
  (var-get archive-operational)
)

;; Fetch archive metadata
(define-read-only (fetch-archive-metadata)
  {
    controller: ARCHIVE_CONTROLLER,
    proofs-archived: (var-get proofs-archived),
    archival-charge: (var-get archival-charge),
    operational: (var-get archive-operational)
  }
)

;; Private Functions

;; Helper for mass operations
(define-private (execute-proof-archival (proof-digest (buff 32)) (annotation (string-ascii 256)))
  (let
    (
      (current-block block-height)
      (sealed-time (unwrap-panic (get-block-info? time current-block)))
    )
    (if (is-none (map-get? temporal-proofs { proof-digest: proof-digest }))
      (begin
        (map-set temporal-proofs
          { proof-digest: proof-digest }
          {
            creator: tx-sender,
            sealed-at: sealed-time,
            block-number: current-block,
            annotation: annotation,
            charge-amount: (var-get archival-charge)
          }
        )
        (map-set proof-authorship
          { proof-digest: proof-digest }
          { author: tx-sender }
        )
        (map-set creator-proof-registry
          { creator: tx-sender }
          { quantity: (+ (fetch-creator-quantity tx-sender) u1) }
        )
        (var-set proofs-archived (+ (var-get proofs-archived) u1))
        { archived: true, digest: proof-digest }
      )
      { archived: false, digest: proof-digest }
    )
  )
)

;; Validation Functions

;; Verify digest format
(define-read-only (verify-digest-format (proof-digest (buff 32)))
  (and 
    (> (len proof-digest) u0)
    (is-eq (len proof-digest) u32)
  )
)

;; Fetch creator metrics
(define-read-only (fetch-creator-metrics (creator principal))
  {
    proofs-created: (fetch-creator-quantity creator),
    cumulative-charges: (* (fetch-creator-quantity creator) (var-get archival-charge))
  }
)