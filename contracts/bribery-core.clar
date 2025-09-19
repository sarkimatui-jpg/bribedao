;; Bribery Core - Anonymous Corruption Reporting System
;; Main contract for handling anonymous bribery reports and community verification

;; Constants
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-REPORT-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-VERIFIED (err u102))
(define-constant ERR-INVALID-VERIFICATION (err u103))
(define-constant ERR-INSUFFICIENT-REPUTATION (err u104))
(define-constant ERR-INVALID-INPUT (err u105))
(define-constant ERR-REPORT-EXPIRED (err u106))
(define-constant ERR-ALREADY-VOTED (err u107))
(define-constant ERR-INVALID-STATUS (err u108))
(define-constant ERR-REWARD-CLAIMED (err u109))

(define-constant CONTRACT-OWNER tx-sender)
(define-constant MIN-VERIFICATION-VOTES u3)
(define-constant VERIFICATION-PERIOD u1440) ;; ~1 week in blocks
(define-constant MIN-REPUTATION-TO-VERIFY u10)
(define-constant VERIFICATION-REWARD u100)
(define-constant REPORTING-REWARD u250)

;; Data Variables
(define-data-var report-id-counter uint u1)
(define-data-var total-reports uint u0)
(define-data-var total-verified-reports uint u0)
(define-data-var reward-pool uint u0)

;; Data Maps

;; Anonymous bribery reports
(define-map reports
  uint ;; report-id
  {
    reporter-hash: (string-ascii 64), ;; Anonymous identifier hash
    incident-type: (string-ascii 20),
    location: (string-ascii 50),
    organization: (string-ascii 50),
    amount-involved: uint,
    description-hash: (string-ascii 64), ;; IPFS hash of detailed description
    evidence-hash: (string-ascii 64), ;; IPFS hash of evidence files
    submit-time: uint,
    status: (string-ascii 15), ;; "pending", "verified", "rejected", "under-review"
    verification-score: uint,
    reward-claimed: bool
  }
)

;; Community verifications for reports
(define-map verifications
  { report-id: uint, verifier: principal }
  {
    vote: bool, ;; true = valid, false = invalid
    confidence: uint, ;; 1-10 confidence score
    verification-time: uint,
    comments-hash: (string-ascii 64) ;; IPFS hash for verification comments
  }
)

;; User reputation and statistics
(define-map user-stats
  principal
  {
    reputation: uint,
    reports-submitted: uint,
    verifications-done: uint,
    accuracy-score: uint, ;; Percentage of correct verifications
    rewards-earned: uint
  }
)

;; Report verification summary
(define-map report-verification-summary
  uint ;; report-id
  {
    positive-votes: uint,
    negative-votes: uint,
    total-verifiers: uint,
    average-confidence: uint,
    verification-complete: bool
  }
)

;; Challenge system for disputed reports
(define-map challenges
  uint ;; report-id
  {
    challenger: principal,
    challenge-reason: (string-ascii 100),
    challenge-time: uint,
    resolved: bool
  }
)

;; Private Functions

;; Generate next report ID
(define-private (get-next-report-id)
  (let ((current-id (var-get report-id-counter)))
    (var-set report-id-counter (+ current-id u1))
    current-id
  )
)

;; Calculate verification score based on votes and confidence
(define-private (calculate-verification-score (positive-votes uint) (negative-votes uint) (avg-confidence uint))
  (let ((total-votes (+ positive-votes negative-votes)))
    (if (is-eq total-votes u0)
        u0
        (/ (* positive-votes avg-confidence) total-votes)
    )
  )
)

;; Update user reputation based on verification accuracy
(define-private (update-user-reputation (user principal) (accurate bool))
  (let ((current-stats (default-to 
                        { reputation: u100, reports-submitted: u0, verifications-done: u0, accuracy-score: u100, rewards-earned: u0 }
                        (map-get? user-stats user))))
    (let ((new-verifications (+ (get verifications-done current-stats) u1))
          (accuracy-adjustment (if accurate u5 (- u0 u3))))
      (map-set user-stats user {
        reputation: (+ (get reputation current-stats) accuracy-adjustment),
        reports-submitted: (get reports-submitted current-stats),
        verifications-done: new-verifications,
        accuracy-score: (get accuracy-score current-stats), ;; Simplified for this version
        rewards-earned: (get rewards-earned current-stats)
      })
      (ok true)
    )
  )
)

;; Check if user has sufficient reputation to verify
(define-private (can-verify (user principal))
  (let ((user-data (default-to 
                    { reputation: u100, reports-submitted: u0, verifications-done: u0, accuracy-score: u100, rewards-earned: u0 }
                    (map-get? user-stats user))))
    (>= (get reputation user-data) MIN-REPUTATION-TO-VERIFY)
  )
)

;; Public Functions

;; Submit anonymous bribery report
(define-public (submit-report 
  (reporter-hash (string-ascii 64))
  (incident-type (string-ascii 20))
  (location (string-ascii 50))
  (organization (string-ascii 50))
  (amount-involved uint)
  (description-hash (string-ascii 64))
  (evidence-hash (string-ascii 64))
)
  (begin
    (asserts! (> (len reporter-hash) u0) ERR-INVALID-INPUT)
    (asserts! (> (len incident-type) u0) ERR-INVALID-INPUT)
    (asserts! (> (len location) u0) ERR-INVALID-INPUT)
    (asserts! (> (len organization) u0) ERR-INVALID-INPUT)
    
    (let ((report-id (get-next-report-id)))
      (map-set reports report-id {
        reporter-hash: reporter-hash,
        incident-type: incident-type,
        location: location,
        organization: organization,
        amount-involved: amount-involved,
        description-hash: description-hash,
        evidence-hash: evidence-hash,
        submit-time: burn-block-height,
        status: "pending",
        verification-score: u0,
        reward-claimed: false
      })
      
      ;; Initialize verification summary
      (map-set report-verification-summary report-id {
        positive-votes: u0,
        negative-votes: u0,
        total-verifiers: u0,
        average-confidence: u0,
        verification-complete: false
      })
      
      ;; Update stats
      (var-set total-reports (+ (var-get total-reports) u1))
      
      ;; Update reporter stats (anonymous tracking)
      (let ((current-stats (default-to 
                            { reputation: u100, reports-submitted: u0, verifications-done: u0, accuracy-score: u100, rewards-earned: u0 }
                            (map-get? user-stats tx-sender))))
        (map-set user-stats tx-sender {
          reputation: (get reputation current-stats),
          reports-submitted: (+ (get reports-submitted current-stats) u1),
          verifications-done: (get verifications-done current-stats),
          accuracy-score: (get accuracy-score current-stats),
          rewards-earned: (get rewards-earned current-stats)
        })
      )
      
      (ok report-id)
    )
  )
)

;; Verify a submitted report
(define-public (verify-report (report-id uint) (vote bool) (confidence uint) (comments-hash (string-ascii 64)))
  (begin
    (asserts! (can-verify tx-sender) ERR-INSUFFICIENT-REPUTATION)
    (asserts! (and (>= confidence u1) (<= confidence u10)) ERR-INVALID-INPUT)
    
    (let ((report-data (map-get? reports report-id)))
      (asserts! (is-some report-data) ERR-REPORT-NOT-FOUND)
      
      (let ((report (unwrap-panic report-data)))
        (asserts! (is-eq (get status report) "pending") ERR-ALREADY-VERIFIED)
        (asserts! (< (- burn-block-height (get submit-time report)) VERIFICATION-PERIOD) ERR-REPORT-EXPIRED)
        
        ;; Check if already voted
        (asserts! (is-none (map-get? verifications { report-id: report-id, verifier: tx-sender })) ERR-ALREADY-VOTED)
        
        ;; Record verification
        (map-set verifications { report-id: report-id, verifier: tx-sender } {
          vote: vote,
          confidence: confidence,
          verification-time: burn-block-height,
          comments-hash: comments-hash
        })
        
        ;; Update verification summary
        (let ((current-summary (unwrap-panic (map-get? report-verification-summary report-id))))
          (let ((new-positive (if vote (+ (get positive-votes current-summary) u1) (get positive-votes current-summary)))
                (new-negative (if vote (get negative-votes current-summary) (+ (get negative-votes current-summary) u1)))
                (new-total (+ (get total-verifiers current-summary) u1)))
            
            (map-set report-verification-summary report-id {
              positive-votes: new-positive,
              negative-votes: new-negative,
              total-verifiers: new-total,
              average-confidence: (get average-confidence current-summary), ;; Simplified calculation
              verification-complete: (>= new-total MIN-VERIFICATION-VOTES)
            })
            
            ;; Update report status if verification complete
            (if (>= new-total MIN-VERIFICATION-VOTES)
                (let ((verification-score (calculate-verification-score new-positive new-negative confidence))
                      (new-status (if (> new-positive new-negative) "verified" "rejected")))
                  (map-set reports report-id (merge report {
                    status: new-status,
                    verification-score: verification-score
                  }))
                  
                  ;; Update total verified reports if verified
                  (if (is-eq new-status "verified")
                      (var-set total-verified-reports (+ (var-get total-verified-reports) u1))
                      true
                  )
                )
                true
            )
          )
        )
        
        ;; Update verifier reputation
        (unwrap-panic (update-user-reputation tx-sender true))
        
        (ok true)
      )
    )
  )
)

;; Challenge a verified report
(define-public (challenge-report (report-id uint) (reason (string-ascii 100)))
  (begin
    (asserts! (can-verify tx-sender) ERR-INSUFFICIENT-REPUTATION)
    (asserts! (> (len reason) u0) ERR-INVALID-INPUT)
    
    (let ((report-data (map-get? reports report-id)))
      (asserts! (is-some report-data) ERR-REPORT-NOT-FOUND)
      (asserts! (is-eq (get status (unwrap-panic report-data)) "verified") ERR-INVALID-STATUS)
      
      (map-set challenges report-id {
        challenger: tx-sender,
        challenge-reason: reason,
        challenge-time: burn-block-height,
        resolved: false
      })
      
      ;; Change status to under-review
      (map-set reports report-id (merge (unwrap-panic report-data) { status: "under-review" }))
      
      (ok true)
    )
  )
)

;; Claim reward for verified report or accurate verification
(define-public (claim-reward (report-id uint))
  (let ((report-data (map-get? reports report-id)))
    (asserts! (is-some report-data) ERR-REPORT-NOT-FOUND)
    
    (let ((report (unwrap-panic report-data)))
      (asserts! (is-eq (get status report) "verified") ERR-INVALID-STATUS)
      (asserts! (not (get reward-claimed report)) ERR-REWARD-CLAIMED)
      
      ;; Mark reward as claimed
      (map-set reports report-id (merge report { reward-claimed: true }))
      
      ;; Update user stats with reward
      (let ((current-stats (default-to 
                            { reputation: u100, reports-submitted: u0, verifications-done: u0, accuracy-score: u100, rewards-earned: u0 }
                            (map-get? user-stats tx-sender))))
        (map-set user-stats tx-sender {
          reputation: (get reputation current-stats),
          reports-submitted: (get reports-submitted current-stats),
          verifications-done: (get verifications-done current-stats),
          accuracy-score: (get accuracy-score current-stats),
          rewards-earned: (+ (get rewards-earned current-stats) REPORTING-REWARD)
        })
      )
      
      (ok REPORTING-REWARD)
    )
  )
)

;; Read-only Functions

;; Get report details
(define-read-only (get-report (report-id uint))
  (map-get? reports report-id)
)

;; Get verification summary for a report
(define-read-only (get-verification-summary (report-id uint))
  (map-get? report-verification-summary report-id)
)

;; Get user statistics
(define-read-only (get-user-stats (user principal))
  (map-get? user-stats user)
)

;; Get verification details
(define-read-only (get-verification (report-id uint) (verifier principal))
  (map-get? verifications { report-id: report-id, verifier: verifier })
)

;; Get challenge information
(define-read-only (get-challenge (report-id uint))
  (map-get? challenges report-id)
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-reports: (var-get total-reports),
    total-verified-reports: (var-get total-verified-reports),
    reward-pool: (var-get reward-pool)
  }
)

;; Check if user can verify reports
(define-read-only (can-user-verify (user principal))
  (can-verify user)
)

