;; DAO Governance - Community governance for Bribedao
;; Handles member management, proposals, voting, and treasury operations

;; Constants
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-MEMBER-NOT-FOUND (err u201))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u202))
(define-constant ERR-ALREADY-VOTED (err u203))
(define-constant ERR-VOTING-ENDED (err u204))
(define-constant ERR-INSUFFICIENT-VOTING-POWER (err u205))
(define-constant ERR-PROPOSAL-ACTIVE (err u206))
(define-constant ERR-INVALID-PROPOSAL-TYPE (err u207))
(define-constant ERR-ALREADY-MEMBER (err u208))

(define-constant CONTRACT-OWNER tx-sender)
(define-constant MIN-VOTING-PERIOD u144) ;; ~1 day in blocks
(define-constant MAX-VOTING-PERIOD u1440) ;; ~10 days in blocks
(define-constant QUORUM-THRESHOLD u30) ;; 30% participation required
(define-constant MIN-VOTING-POWER u5)

;; Data Variables
(define-data-var proposal-id-counter uint u1)
(define-data-var total-members uint u0)
(define-data-var total-voting-power uint u0)
(define-data-var treasury-balance uint u0)

;; Data Maps

;; DAO Members and their governance rights
(define-map members
  principal
  {
    voting-power: uint,
    join-date: uint,
    member-type: (string-ascii 15), ;; "verified", "contributor", "moderator"
    delegated-to: (optional principal),
    active: bool
  }
)

;; Governance proposals
(define-map proposals
  uint ;; proposal-id
  {
    proposer: principal,
    proposal-type: (string-ascii 20), ;; "parameter", "treasury", "member", "system"
    title: (string-ascii 100),
    description-hash: (string-ascii 64), ;; IPFS hash of detailed description
    target: (optional principal), ;; Target address for treasury/member proposals
    amount: (optional uint), ;; Amount for treasury proposals
    parameter-name: (optional (string-ascii 30)), ;; Parameter to change
    parameter-value: (optional uint), ;; New parameter value
    start-block: uint,
    end-block: uint,
    status: (string-ascii 15), ;; "active", "passed", "failed", "executed"
    votes-for: uint,
    votes-against: uint,
    total-voters: uint
  }
)

;; Individual votes on proposals
(define-map votes
  { proposal-id: uint, voter: principal }
  {
    vote: bool, ;; true = for, false = against
    voting-power: uint,
    vote-time: uint
  }
)

;; Member application system
(define-map member-applications
  principal
  {
    applicant: principal,
    application-time: uint,
    endorser: principal,
    status: (string-ascii 15), ;; "pending", "approved", "rejected"
    contribution-description: (string-ascii 200)
  }
)

;; Treasury operations tracking
(define-map treasury-operations
  uint ;; operation-id
  {
    operation-type: (string-ascii 20), ;; "deposit", "withdrawal", "reward"
    amount: uint,
    recipient: (optional principal),
    authorized-by: principal,
    timestamp: uint,
    proposal-id: (optional uint)
  }
)

;; Voting delegations
(define-map delegations
  { delegator: principal, delegate: principal }
  {
    delegation-time: uint,
    active: bool
  }
)

;; Private Functions

;; Generate next proposal ID
(define-private (get-next-proposal-id)
  (let ((current-id (var-get proposal-id-counter)))
    (var-set proposal-id-counter (+ current-id u1))
    current-id
  )
)

;; Calculate effective voting power including delegations
(define-private (get-effective-voting-power (user principal))
  (let ((member-data (map-get? members user)))
    (if (is-some member-data)
        (get voting-power (unwrap-panic member-data))
        u0
    )
  )
)

;; Check if proposal has reached quorum
(define-private (check-quorum (total-voters uint))
  (let ((required-participation (/ (* (var-get total-voting-power) QUORUM-THRESHOLD) u100)))
    (>= total-voters required-participation)
  )
)

;; Calculate voting result
(define-private (calculate-proposal-result (votes-for uint) (votes-against uint) (total-voters uint))
  (and (check-quorum total-voters) (> votes-for votes-against))
)

;; Public Functions

;; Apply for DAO membership
(define-public (apply-for-membership (endorser principal) (contribution-description (string-ascii 200)))
  (begin
    (asserts! (> (len contribution-description) u0) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? members tx-sender)) ERR-ALREADY-MEMBER)
    (asserts! (is-some (map-get? members endorser)) ERR-MEMBER-NOT-FOUND)
    
    (map-set member-applications tx-sender {
      applicant: tx-sender,
      application-time: burn-block-height,
      endorser: endorser,
      status: "pending",
      contribution-description: contribution-description
    })
    
    (ok true)
  )
)

;; Approve membership application (for verified members)
(define-public (approve-membership (applicant principal))
  (begin
    (let ((member-data (map-get? members tx-sender)))
      (asserts! (is-some member-data) ERR-MEMBER-NOT-FOUND)
      (asserts! (>= (get voting-power (unwrap-panic member-data)) MIN-VOTING-POWER) ERR-INSUFFICIENT-VOTING-POWER)
    )
    
    (let ((application (map-get? member-applications applicant)))
      (asserts! (is-some application) ERR-MEMBER-NOT-FOUND)
      (asserts! (is-eq (get status (unwrap-panic application)) "pending") ERR-UNAUTHORIZED)
      
      ;; Add new member
      (map-set members applicant {
        voting-power: u5, ;; Initial voting power
        join-date: burn-block-height,
        member-type: "contributor",
        delegated-to: none,
        active: true
      })
      
      ;; Update application status
      (map-set member-applications applicant (merge (unwrap-panic application) { status: "approved" }))
      
      ;; Update totals
      (var-set total-members (+ (var-get total-members) u1))
      (var-set total-voting-power (+ (var-get total-voting-power) u5))
      
      (ok true)
    )
  )
)

;; Create a governance proposal
(define-public (create-proposal 
  (proposal-type (string-ascii 20))
  (title (string-ascii 100))
  (description-hash (string-ascii 64))
  (target (optional principal))
  (amount (optional uint))
  (parameter-name (optional (string-ascii 30)))
  (parameter-value (optional uint))
  (voting-period uint)
)
  (begin
    (asserts! (>= (get-effective-voting-power tx-sender) MIN-VOTING-POWER) ERR-INSUFFICIENT-VOTING-POWER)
    (asserts! (and (>= voting-period MIN-VOTING-PERIOD) (<= voting-period MAX-VOTING-PERIOD)) ERR-UNAUTHORIZED)
    (asserts! (> (len title) u0) ERR-UNAUTHORIZED)
    
    (let ((proposal-id (get-next-proposal-id))
          (end-block (+ burn-block-height voting-period)))
      
      (map-set proposals proposal-id {
        proposer: tx-sender,
        proposal-type: proposal-type,
        title: title,
        description-hash: description-hash,
        target: target,
        amount: amount,
        parameter-name: parameter-name,
        parameter-value: parameter-value,
        start-block: burn-block-height,
        end-block: end-block,
        status: "active",
        votes-for: u0,
        votes-against: u0,
        total-voters: u0
      })
      
      (ok proposal-id)
    )
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (begin
    (let ((voting-power (get-effective-voting-power tx-sender)))
      (asserts! (>= voting-power MIN-VOTING-POWER) ERR-INSUFFICIENT-VOTING-POWER)
      
      (let ((proposal-data (map-get? proposals proposal-id)))
        (asserts! (is-some proposal-data) ERR-PROPOSAL-NOT-FOUND)
        
        (let ((proposal (unwrap-panic proposal-data)))
          (asserts! (is-eq (get status proposal) "active") ERR-VOTING-ENDED)
          (asserts! (< burn-block-height (get end-block proposal)) ERR-VOTING-ENDED)
          (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: tx-sender })) ERR-ALREADY-VOTED)
          
          ;; Record vote
          (map-set votes { proposal-id: proposal-id, voter: tx-sender } {
            vote: vote,
            voting-power: voting-power,
            vote-time: burn-block-height
          })
          
          ;; Update proposal vote counts
          (let ((new-votes-for (if vote (+ (get votes-for proposal) voting-power) (get votes-for proposal)))
                (new-votes-against (if vote (get votes-against proposal) (+ (get votes-against proposal) voting-power)))
                (new-total-voters (+ (get total-voters proposal) u1)))
            
            (map-set proposals proposal-id (merge proposal {
              votes-for: new-votes-for,
              votes-against: new-votes-against,
              total-voters: new-total-voters
            }))
          )
          
          (ok true)
        )
      )
    )
  )
)

;; Execute a passed proposal
(define-public (execute-proposal (proposal-id uint))
  (let ((proposal-data (map-get? proposals proposal-id)))
    (asserts! (is-some proposal-data) ERR-PROPOSAL-NOT-FOUND)
    
    (let ((proposal (unwrap-panic proposal-data)))
      (asserts! (>= burn-block-height (get end-block proposal)) ERR-PROPOSAL-ACTIVE)
      (asserts! (is-eq (get status proposal) "active") ERR-VOTING-ENDED)
      
      ;; Check if proposal passed
      (let ((passed (calculate-proposal-result (get votes-for proposal) (get votes-against proposal) (get total-voters proposal))))
        (if passed
            (begin
              (map-set proposals proposal-id (merge proposal { status: "passed" }))
              ;; Additional execution logic would go here based on proposal type
              (ok true)
            )
            (begin
              (map-set proposals proposal-id (merge proposal { status: "failed" }))
              (ok false)
            )
        )
      )
    )
  )
)

;; Delegate voting power to another member
(define-public (delegate-voting-power (delegate principal))
  (begin
    (asserts! (is-some (map-get? members tx-sender)) ERR-MEMBER-NOT-FOUND)
    (asserts! (is-some (map-get? members delegate)) ERR-MEMBER-NOT-FOUND)
    (asserts! (not (is-eq tx-sender delegate)) ERR-UNAUTHORIZED)
    
    ;; Update delegation
    (map-set members tx-sender (merge (unwrap-panic (map-get? members tx-sender)) { delegated-to: (some delegate) }))
    
    (map-set delegations { delegator: tx-sender, delegate: delegate } {
      delegation-time: burn-block-height,
      active: true
    })
    
    (ok true)
  )
)

;; Update member voting power (for moderators)
(define-public (update-voting-power (member principal) (new-power uint))
  (begin
    ;; Only moderators or contract owner can update voting power
    (let ((caller-data (map-get? members tx-sender)))
      (asserts! (or (is-eq tx-sender CONTRACT-OWNER)
                    (and (is-some caller-data) 
                         (is-eq (get member-type (unwrap-panic caller-data)) "moderator")))
                ERR-UNAUTHORIZED)
    )
    
    (let ((member-data (map-get? members member)))
      (asserts! (is-some member-data) ERR-MEMBER-NOT-FOUND)
      
      (let ((old-power (get voting-power (unwrap-panic member-data))))
        (map-set members member (merge (unwrap-panic member-data) { voting-power: new-power }))
        
        ;; Update total voting power
        (var-set total-voting-power (+ (- (var-get total-voting-power) old-power) new-power))
        
        (ok true)
      )
    )
  )
)

;; Read-only Functions

;; Get member information
(define-read-only (get-member (member principal))
  (map-get? members member)
)

;; Get proposal details
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

;; Get vote information
(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

;; Get member application
(define-read-only (get-member-application (applicant principal))
  (map-get? member-applications applicant)
)

;; Get delegation information
(define-read-only (get-delegation (delegator principal) (delegate principal))
  (map-get? delegations { delegator: delegator, delegate: delegate })
)

;; Get DAO statistics
(define-read-only (get-dao-stats)
  {
    total-members: (var-get total-members),
    total-voting-power: (var-get total-voting-power),
    treasury-balance: (var-get treasury-balance),
    total-proposals: (- (var-get proposal-id-counter) u1)
  }
)

;; Check if user is a member
(define-read-only (is-member (user principal))
  (is-some (map-get? members user))
)

;; Get effective voting power including delegations
(define-read-only (get-user-voting-power (user principal))
  (get-effective-voting-power user)
)

